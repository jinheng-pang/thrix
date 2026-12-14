import Foundation

/// The words under a place's name in place search.
enum PlaceText {
    /// How far away, in the phone's units: "600 m" or "1.1 km", or "490 ft" or "0.4 mi".
    static func distance(_ metres: Double, usesMiles: Bool) -> String {
        usesMiles ? imperial(metres) : metric(metres)
    }

    private static func metric(_ metres: Double) -> String {
        let rounded = (metres / 10).rounded() * 10
        if rounded < 1_000 { return "\(Int(rounded)) m" }
        return large(metres / 1_000, "km")
    }

    private static func imperial(_ metres: Double) -> String {
        let miles = metres / 1_609.344
        if miles < 0.1 { return "\(Int((metres * 3.28084 / 10).rounded() * 10)) ft" }
        return large(miles, "mi")
    }

    /// One decimal place under 10, such as "1.1 km", and whole ones from there, such as "12 km".
    private static func large(_ value: Double, _ unit: String) -> String {
        value < 9.95 ? String(format: "%.1f %@", value, unit) : "\(Int(value.rounded())) \(unit)"
    }

    /// Such as "3 hauls · 1.1 km" for one of your places, or "Brunswick · 600 m" for one on
    /// the map, leaving out whatever's missing.
    static func detail(hauls: Int?, area: String, distance: String?) -> String {
        let hauls = hauls.map { $0 == 1 ? "1 haul" : "\($0) hauls" }
        // Your places show how far away they are, or where they are if that's not known.
        let rest: [String?] = hauls == nil ? [area, distance] : [distance ?? area]
        return ([hauls] + rest).compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }
}
