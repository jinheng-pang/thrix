import SwiftUI
import UIKit

/// One photo in the collection: a white frame, plus a spinner if it's being prettified.
final class PhotoTile: UICollectionViewCell {
    static let reuseID = "PhotoTile"

    var zoom = Zoom(.three) {
        didSet { if zoom != oldValue { setNeedsLayout() } }
    }

    private let photo = UIImageView()
    /// The item shown, as a tile is reused for others while scrolling.
    private var shown: Item.ID?
    private var loading: Task<Void, Never>?
    private let badge = UIView()
    private let spinner = UIActivityIndicatorView(style: .medium)

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.backgroundColor = .white
        contentView.layer.cornerCurve = .continuous
        photo.contentMode = .scaleAspectFill
        photo.clipsToBounds = true
        // Blank until its photo is ready.
        photo.backgroundColor = UIColor(Color.blank)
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

    /// Its label is worked out when VoiceOver asks, so it says "Today" on the right day.
    private var item: Item?

    func show(_ item: Item, photo load: @escaping (Item) async -> UIImage?) {
        self.item = item
        if shown != item.id {
            shown = item.id
            photo.image = nil
            loading?.cancel()
            loading = Task { [weak self] in
                let image = await load(item)
                guard let self, !Task.isCancelled, shown == item.id else { return }
                photo.image = image
                // Tries again the next time it's shown.
                if image == nil { shown = nil }
            }
        }
        badge.isHidden = !item.isPrettifying
        if item.isPrettifying { spinner.startAnimating() } else { spinner.stopAnimating() }
    }

    override var accessibilityLabel: String? {
        get { item?.spokenLabel(today: HaulDate(.now)) }
        set {}
    }

    override var isHighlighted: Bool {
        didSet { contentView.alpha = isHighlighted ? 0.7 : 1 }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let radius = zoom.blend(\.style.cornerRadius)
        let frameWidth = zoom.blend(\.style.frameWidth)
        let badgeSize = zoom.blend(\.style.badgeSize)
        let badgeInset = zoom.blend(\.style.badgeInset)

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
