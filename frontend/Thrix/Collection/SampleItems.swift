#if DEBUG
import UIKit

/// Made-up items for previews and tests. Left out of the App Store version.
@MainActor
enum SampleItems {
    /// A haul for every eight items.
    static let hauls: [Haul] = (0..<8).map { index in
        Haul(
            id: UUID(), name: ["Savers Brunswick", "Vinted", "Camberwell Sunday Market", "Gift from Mum"][index % 4],
            date: HaulDate(Date(timeIntervalSinceNow: -Double(index) * 8 * 1.7 * 86_400)), itemCount: 8)
    }

    static let all: [SavedItem] = (0..<64).map { index in
        // Every other day or so, going back a few months.
        let daysAgo = Double(index) * 1.7
        // The first has every extra photo it can, and some have none.
        let extras = index == 0 ? 5 : index % 3
        return SavedItem(
            id: UUID(), batch: UUID(), haul: hauls[index / 8].id,
            loggedAt: Date(timeIntervalSinceNow: -daysAgo * 86_400),
            position: 0, mainPhoto: UUID(), smallPhoto: nil,
            extraPhotos: (0..<extras).map { _ in UUID() }, notes: notes[index % notes.count])
    }

    /// A new phone copy that has a photo of each sample item, but no list until it's fetched.
    static func copy() -> PhoneCopy {
        let copy = PhoneCopy(folder: .temporaryDirectory.appending(path: "SampleItems-\(UUID())"))
        for (index, item) in all.enumerated() {
            if let jpeg = photos[(index * 5 + index / 7) % photos.count].jpegData(compressionQuality: 0.8) {
                copy.keepPhoto(jpeg, of: item.mainPhoto)
            }
        }
        return copy
    }

    private static let notes = [
        "Flea market, Sunday stall by the gate.\nSmall hole on the left cuff.",
        "Salvation Army on 5th · $18 · size M",
        "",
    ]

    private static let photos: [UIImage] = {
        let garments = ["tshirt.fill", "jacket.fill", "coat.fill", "shoe.2.fill", "hat.cap.fill", "handbag.fill"]
        let walls: [UIColor] = [
            UIColor(red: 0.89, green: 0.85, blue: 0.78, alpha: 1),
            UIColor(red: 0.80, green: 0.84, blue: 0.82, alpha: 1),
            UIColor(red: 0.86, green: 0.80, blue: 0.78, alpha: 1),
        ]
        let fabrics: [UIColor] = [
            UIColor(red: 0.20, green: 0.27, blue: 0.40, alpha: 1),
            UIColor(red: 0.55, green: 0.24, blue: 0.20, alpha: 1),
            UIColor(red: 0.36, green: 0.40, blue: 0.25, alpha: 1),
            UIColor(red: 0.45, green: 0.33, blue: 0.24, alpha: 1),
        ]
        return (0..<12).map { index in
            photo(
                of: garments[index % garments.count],
                fabric: fabrics[index % fabrics.count],
                wall: walls[(index + index / 3) % walls.count])
        }
    }()

    private static func photo(of garment: String, fabric: UIColor, wall: UIColor) -> UIImage {
        let size = CGSize(width: 400, height: 500)
        return UIGraphicsImageRenderer(size: size).image { context in
            wall.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            let symbol = UIImage(systemName: garment) ?? UIImage(systemName: "tshirt.fill")!
            let scale = min(290 / symbol.size.width, 330 / symbol.size.height)
            let drawn = CGSize(width: symbol.size.width * scale, height: symbol.size.height * scale)
            symbol.withTintColor(fabric).draw(
                in: CGRect(
                    x: (size.width - drawn.width) / 2, y: (size.height - drawn.height) / 2,
                    width: drawn.width, height: drawn.height))
        }
    }
}
#endif
