import CoreGraphics

/// How many columns of photos the collection shows.
enum ZoomLevel: Int, CaseIterable {
    case one = 1, three = 3, five = 5

    /// Where it's remembered.
    static let savedKey = "collectionZoom"

    var columns: Int { rawValue }

    var closer: ZoomLevel? {
        switch self {
        case .one: nil
        case .three: .one
        case .five: .three
        }
    }

    var further: ZoomLevel? {
        switch self {
        case .one: .three
        case .three: .five
        case .five: nil
        }
    }

    var style: TileStyle {
        switch self {
        case .one:
            TileStyle(gap: 14, cornerRadius: 28, frameWidth: 4, badgeSize: 36, badgeInset: 12)
        case .three:
            TileStyle(gap: 8, cornerRadius: 18, frameWidth: 3, badgeSize: 28, badgeInset: 6)
        case .five:
            TileStyle(gap: 5, cornerRadius: 12, frameWidth: 2, badgeSize: 22, badgeInset: 3)
        }
    }
}

/// How photos look at one zoom level.
struct TileStyle {
    /// Between one photo and the next.
    let gap: CGFloat
    let cornerRadius: CGFloat
    let frameWidth: CGFloat
    let badgeSize: CGFloat
    let badgeInset: CGFloat
}

/// How far in the collection is zoomed, which is between two levels during a pinch.
struct Zoom: Equatable {
    var closer: ZoomLevel
    var further: ZoomLevel
    /// 0 is fully at `closer`, 1 is fully at `further`.
    var progress: CGFloat

    init(_ level: ZoomLevel) {
        self.init(from: level, to: level, progress: 0)
    }

    init(from closer: ZoomLevel, to further: ZoomLevel, progress: CGFloat) {
        self.closer = closer
        self.further = further
        self.progress = progress
    }

    /// Blends a number that differs by level.
    func blend(_ value: (ZoomLevel) -> CGFloat) -> CGFloat {
        value(closer) + (value(further) - value(closer)) * progress
    }

    /// The level to snap to when the fingers lift. `velocity` is positive when spreading apart.
    func settled(velocity: CGFloat) -> ZoomLevel {
        if abs(velocity) > 1 { return velocity > 0 ? closer : further }
        return progress < 0.5 ? closer : further
    }
}

/// What's being pinched. It stays under the fingers while the grid zooms around it.
struct PinchAnchor {
    /// Which photo in the grid.
    let index: Int
    /// Where in that photo, as a fraction of its size.
    let fraction: CGPoint
    /// Where that is on the screen.
    var point: CGPoint
}

/// Where each photo goes in the grid.
struct PhotoGridGeometry: Equatable {
    var screen: CGSize
    var count: Int
    /// Space kept clear above the first row and below the last.
    var top: CGFloat = 0
    var bottom: CGFloat = 0

    /// Either side of the grid.
    static let margin: CGFloat = 20
    /// Width over height.
    static let photoShape: CGFloat = 4 / 5

    // MARK: At one level

    func tileWidth(_ level: ZoomLevel) -> CGFloat {
        let gaps = level.style.gap * CGFloat(level.columns - 1)
        return max(1, (screen.width - 2 * Self.margin - gaps) / CGFloat(level.columns))
    }

    func frame(_ index: Int, _ level: ZoomLevel) -> CGRect {
        let tileWidth = tileWidth(level), tileHeight = tileWidth / Self.photoShape, gap = level.style.gap
        return CGRect(
            x: Self.margin + CGFloat(index % level.columns) * (tileWidth + gap),
            y: top + CGFloat(index / level.columns) * (tileHeight + gap),
            width: tileWidth, height: tileHeight)
    }

    func height(_ level: ZoomLevel) -> CGFloat {
        (count > 0 ? frame(count - 1, level).maxY : top) + bottom
    }

    // MARK: While zooming

    /// The zoom that makes photos this wide, stopping at the closest and furthest levels.
    func zoom(tileWidth target: CGFloat) -> Zoom {
        guard let further = ZoomLevel.allCases.first(where: { tileWidth($0) < target })
        else { return Zoom(.five) }
        guard let closer = further.closer else { return Zoom(.one) }
        let progress = (tileWidth(closer) - target) / (tileWidth(closer) - tileWidth(further))
        return Zoom(from: closer, to: further, progress: progress)
    }

    /// Pinching here on the screen, which holds on to the nearest photo.
    func anchor(at point: CGPoint, scrolled: CGFloat, _ level: ZoomLevel) -> PinchAnchor? {
        let inGrid = CGPoint(x: point.x, y: point.y + scrolled)
        func distance(_ index: Int) -> CGFloat {
            let photo = frame(index, level)
            return hypot(photo.midX - inGrid.x, photo.midY - inGrid.y)
        }
        guard let nearest = (0..<count).min(by: { distance($0) < distance($1) })
        else { return nil }
        let photo = frame(nearest, level)
        return PinchAnchor(
            index: nearest,
            fraction: CGPoint(
                x: (inGrid.x - photo.minX) / photo.width,
                y: (inGrid.y - photo.minY) / photo.height),
            point: point)
    }

    /// Pinching the middle of this photo.
    func anchor(on index: Int, scrolled: CGFloat, _ level: ZoomLevel) -> PinchAnchor {
        let photo = frame(index, level)
        return PinchAnchor(
            index: index, fraction: CGPoint(x: 0.5, y: 0.5),
            point: CGPoint(x: photo.midX, y: photo.midY - scrolled))
    }

    /// How far to scroll so the anchor stays put.
    func scrolled(_ zoom: Zoom, _ anchor: PinchAnchor) -> CGFloat {
        zoom.blend { restingScroll($0, anchor) }
    }

    /// Like Apple Photos, zooming shows one level's grid fading into the next, both scaled so
    /// their photos match in size. This is where a photo goes in the grid for `level`.
    func frame(_ index: Int, _ level: ZoomLevel, _ zoom: Zoom, _ anchor: PinchAnchor) -> CGRect {
        let scale = zoom.blend(tileWidth) / tileWidth(level)
        // Where the fingers are in this grid: exactly on the anchor, easing to wherever lines
        // the grid up with the screen as the zoom arrives at this level.
        let away = level == zoom.closer ? zoom.progress : 1 - zoom.progress
        let resting = CGPoint(
            x: anchor.point.x, y: anchor.point.y + restingScroll(level, anchor))
        let exact = point(anchor, level)
        let pinched = CGPoint(
            x: resting.x + (exact.x - resting.x) * away,
            y: resting.y + (exact.y - resting.y) * away)
        let frame = frame(index, level)
        return CGRect(
            x: anchor.point.x + (frame.minX - pinched.x) * scale,
            y: anchor.point.y + (frame.minY - pinched.y) * scale + scrolled(zoom, anchor),
            width: frame.width * scale, height: frame.height * scale)
    }

    /// The anchor's place in the grid for `level`.
    private func point(_ anchor: PinchAnchor, _ level: ZoomLevel) -> CGPoint {
        let frame = frame(anchor.index, level)
        return CGPoint(
            x: frame.minX + anchor.fraction.x * frame.width,
            y: frame.minY + anchor.fraction.y * frame.height)
    }

    private func restingScroll(_ level: ZoomLevel, _ anchor: PinchAnchor) -> CGFloat {
        let end = height(level) - screen.height
        return max(0, min(point(anchor, level).y - anchor.point.y, end))
    }
}
