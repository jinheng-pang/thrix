import SwiftUI
import UIKit

/// One photo in the collection: a white frame, plus a spinner if it's being prettified.
final class PhotoTile: UICollectionViewCell {
    static let reuseID = "PhotoTile"

    var zoom = Zoom(.three) {
        didSet { if zoom != oldValue { setNeedsLayout() } }
    }

    private let photo = UIImageView()
    private let badge = UIView()
    private let spinner = UIActivityIndicatorView(style: .medium)

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.backgroundColor = .white
        contentView.layer.cornerCurve = .continuous
        photo.contentMode = .scaleAspectFill
        photo.clipsToBounds = true
        photo.layer.cornerCurve = .continuous
        badge.backgroundColor = UIColor(Color.ink)
        badge.layer.borderColor = UIColor.white.cgColor
        badge.layer.borderWidth = 2
        spinner.color = .white
        badge.addSubview(spinner)
        contentView.addSubview(photo)
        contentView.addSubview(badge)
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.06
        layer.shadowRadius = 5
        layer.shadowOffset = CGSize(width: 0, height: 2)
        isAccessibilityElement = true
        accessibilityTraits = [.button, .image]
    }

    required init?(coder: NSCoder) { fatalError("Not used") }

    func show(_ item: Item) {
        photo.image = item.mainPhoto
        badge.isHidden = !item.isPrettifying
        if item.isPrettifying { spinner.startAnimating() } else { spinner.stopAnimating() }
        let date = item.loggedAt.formatted(date: .long, time: .omitted)
        accessibilityLabel = "Item logged \(date)" + (item.isPrettifying ? ", prettifying" : "")
    }

    override var isHighlighted: Bool {
        didSet { contentView.alpha = isHighlighted ? 0.7 : 1 }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let radius = zoom.blend { [.one: 28, .three: 18, .five: 12][$0]! }
        let frameWidth = zoom.blend { [.one: 4, .three: 3, .five: 2][$0]! }
        let badgeSize = zoom.blend { [.one: 36, .three: 28, .five: 22][$0]! }
        let badgeInset = zoom.blend { [.one: 12, .three: 6, .five: 3][$0]! }

        contentView.frame = bounds
        contentView.layer.cornerRadius = radius
        layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: radius).cgPath
        photo.frame = bounds.insetBy(dx: frameWidth, dy: frameWidth)
        photo.layer.cornerRadius = radius - frameWidth
        badge.frame = CGRect(
            x: bounds.maxX - badgeInset - badgeSize, y: badgeInset,
            width: badgeSize, height: badgeSize)
        badge.layer.cornerRadius = badgeSize / 2
        spinner.center = CGPoint(x: badgeSize / 2, y: badgeSize / 2)
        // The system's spinner is 20 points wide.
        spinner.transform = CGAffineTransform(scaleX: badgeSize / 40, y: badgeSize / 40)
    }
}
