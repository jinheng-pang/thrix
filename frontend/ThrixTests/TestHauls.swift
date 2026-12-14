import Foundation
@testable import Thrix

extension ChosenHaul {
    /// A haul made on the phone, not saved yet.
    static func new(named name: String, date: HaulDate = HaulDate(year: 2026, month: 12, day: 14)) -> ChosenHaul {
        ChosenHaul(haul: Haul(id: UUID(), name: name, date: date, itemCount: 0), isNew: true)
    }

    static func saved(_ haul: Haul) -> ChosenHaul {
        ChosenHaul(haul: haul, isNew: false)
    }
}
