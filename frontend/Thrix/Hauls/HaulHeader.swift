/// What the top of a haul's page says.
struct HaulHeader: Equatable {
    /// The haul's name. A haul at a place has the place's name.
    let name: String
    /// Where its place is, such as "Camberwell". Nil hides that line: a haul with no
    /// place, or a place with no area.
    let area: String?
    /// Such as "Sat 12 Dec · 8 items".
    let detail: String

    /// `area` is its place's, once hauls have places (#13).
    init(haul: Haul, area: String? = nil, today: HaulDate) {
        name = haul.name
        self.area = area.flatMap { $0.allSatisfy(\.isWhitespace) ? nil : $0 }
        detail = haul.summary(today: today)
    }
}
