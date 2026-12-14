/// What the top of a haul's page says.
struct HaulHeader: Equatable {
    /// The haul's name. A haul at a place has the place's name.
    let name: String
    /// Where its place is, such as "Camberwell". Nil hides that line: a haul with no
    /// place, or a place with no area.
    let area: String?
    /// Such as "Sat 12 Dec · 8 items".
    let detail: String

    init(haul: Haul, today: HaulDate) {
        name = haul.name
        area = haul.place.flatMap { $0.area.allSatisfy(\.isWhitespace) ? nil : $0.area }
        detail = haul.summary(today: today)
    }
}
