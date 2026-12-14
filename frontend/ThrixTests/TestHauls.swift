import Foundation
@testable import Thrix

extension ChosenHaul {
    /// A haul made on the phone, not saved yet.
    static func new(named name: String, date: HaulDate = HaulDate(year: 2026, month: 12, day: 14)) -> ChosenHaul {
        ChosenHaul(haul: Haul(id: UUID(), name: name, date: date, itemCount: 0), isNew: true)
    }

    /// A haul at a place, made on the phone, not saved yet.
    static func new(at place: Place, date: HaulDate = HaulDate(year: 2026, month: 12, day: 14)) -> ChosenHaul {
        ChosenHaul(haul: Haul(id: UUID(), place: place, date: date, itemCount: 0), isNew: true)
    }

    static func saved(_ haul: Haul) -> ChosenHaul {
        ChosenHaul(haul: haul, isNew: false)
    }
}

extension Place {
    /// An op shop found on Apple Maps, with Apple's ID.
    static let savers = Place(
        id: UUID(), name: "Savers Brunswick", latitude: -37.7679, longitude: 144.9614, area: "Brunswick",
        source: .apple, appleId: "I5A2B")

    /// A market dropped as a custom pin, with no area.
    static let pin = Place(
        id: UUID(), name: "Kilo sale", latitude: -37.8, longitude: 145.0, area: "", source: .pin, appleId: nil)
}
