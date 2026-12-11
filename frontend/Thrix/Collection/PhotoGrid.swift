import SwiftUI
import UIKit

/// How far the grid has scrolled, for the views that float over it.
@MainActor @Observable
final class PhotoGridPosition {
    /// 0 at the top, growing as the person scrolls down.
    fileprivate(set) var scrolled: CGFloat = 0
    /// The first item they can see.
    fileprivate(set) var topItem: Item?
}

/// A grid of photos that pinches to zoom, like Apple Photos.
struct PhotoGrid: UIViewRepresentable {
    let items: [Item]
    @Binding var level: ZoomLevel
    let position: PhotoGridPosition
    /// Space to keep clear above the first row and below the last.
    let top: CGFloat
    let bottom: CGFloat
    /// The part of `top` that still covers the photos after scrolling.
    let topCover: CGFloat
    /// Goes up each time the grid should jump to the top.
    let jumpsToTop: Int
    let onTap: (Item) -> Void

    func makeUIView(context: Context) -> PhotoGridUIView {
        PhotoGridUIView(level: level, position: position, jumpsToTop: jumpsToTop)
    }

    func updateUIView(_ grid: PhotoGridUIView, context: Context) {
        grid.onTap = onTap
        grid.onZoom = { level = $0 }
        grid.topCover = topCover
        grid.setSpace(top: top, bottom: bottom)
        grid.items = items
        grid.jump(jumpsToTop)
    }
}

final class PhotoGridUIView: UICollectionView {
    var items: [Item] = [] {
        didSet {
            guard items != oldValue else { return }
            // The item being pinched may be gone.
            if grid.anchor != nil {
                stopGliding()
                grid.zoom = Zoom(level)
                grid.anchor = nil
            }
            reloadData()
        }
    }
    var onTap: (Item) -> Void = { _ in }
    var onZoom: (ZoomLevel) -> Void = { _ in }
    var topCover: CGFloat = 0

    private let grid: PhotoGridLayout
    private let position: PhotoGridPosition
    private var level: ZoomLevel
    private var jumpsToTop: Int

    private var tileWidthBeforePinch: CGFloat = 0

    /// The glide to a level after the fingers lift.
    private struct Glide {
        let link: CADisplayLink
        let start: CFTimeInterval
        let from: CGFloat
        let to: ZoomLevel
    }

    private var glide: Glide?

    init(level: ZoomLevel, position: PhotoGridPosition, jumpsToTop: Int) {
        self.level = level
        self.position = position
        self.jumpsToTop = jumpsToTop
        grid = PhotoGridLayout(zoom: Zoom(level))
        super.init(frame: .zero, collectionViewLayout: grid)
        backgroundColor = .clear
        contentInsetAdjustmentBehavior = .never
        alwaysBounceVertical = true
        dataSource = self
        delegate = self
        register(PhotoTile.self, forCellWithReuseIdentifier: PhotoTile.reuseID)
        addGestureRecognizer(UIPinchGestureRecognizer(target: self, action: #selector(pinched)))
    }

    required init?(coder: NSCoder) { fatalError("Not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        reportPosition()
    }

    func setSpace(top: CGFloat, bottom: CGFloat) {
        guard grid.top != top || grid.bottom != bottom else { return }
        grid.top = top
        grid.bottom = bottom
        verticalScrollIndicatorInsets = UIEdgeInsets(top: top, left: 0, bottom: bottom, right: 0)
        grid.invalidateLayout()
    }

    func jump(_ jumps: Int) {
        guard jumps != jumpsToTop else { return }
        jumpsToTop = jumps
        setContentOffset(.zero, animated: !UIAccessibility.isReduceMotionEnabled)
    }

    private func reportPosition() {
        if position.scrolled != contentOffset.y { position.scrolled = contentOffset.y }
        // While zooming, there are two grids, so wait to see which wins.
        guard grid.anchor == nil else { return }
        let firstVisible = items.indices.first {
            grid.geometry.frame($0, level).maxY > contentOffset.y + topCover
        }
        let topItem = firstVisible.map { items[$0] } ?? items.last
        if position.topItem != topItem { position.topItem = topItem }
    }

    // MARK: Zooming

    @objc private func pinched(_ pinch: UIPinchGestureRecognizer) {
        switch pinch.state {
        case .began:
            stopGliding()
            // If it was still gliding, carry on zooming around the same photo.
            grid.anchor = grid.anchor ?? anchor(at: pinch.location(in: self))
            tileWidthBeforePinch = grid.zoom.blend(grid.geometry.tileWidth)
            // Otherwise scrolling would fight with the pinch over where things go.
            isScrollEnabled = false
        case .changed:
            // With one finger left, the middle of the pinch jumps to that finger.
            if pinch.numberOfTouches > 1 {
                grid.anchor?.point.y = pinch.location(in: self).y - contentOffset.y
            }
            show(grid.geometry.zoom(tileWidth: tileWidthBeforePinch * pinch.scale))
        case .ended, .cancelled, .failed:
            isScrollEnabled = true
            glide(to: grid.zoom.settled(velocity: pinch.state == .ended ? pinch.velocity : 0))
        default:
            break
        }
    }

    /// Zooms one level, for VoiceOver.
    private func zoom(to level: ZoomLevel?) -> Bool {
        guard let level else { return false }
        stopGliding()
        grid.anchor = anchor(at: CGPoint(x: bounds.midX, y: bounds.midY))
        show(Zoom(level))
        finishZoom(at: level)
        let columns = level.columns == 1 ? "1 column" : "\(level.columns) columns"
        UIAccessibility.post(notification: .announcement, argument: columns)
        return true
    }

    private func anchor(at point: CGPoint) -> PinchAnchor? {
        func distance(_ index: Int) -> CGFloat {
            let frame = grid.geometry.frame(index, level)
            return hypot(frame.midX - point.x, frame.midY - point.y)
        }
        guard let item = items.indices.min(by: { distance($0) < distance($1) }) else { return nil }
        let frame = grid.geometry.frame(item, level)
        return PinchAnchor(
            item: item,
            fraction: CGPoint(
                x: (point.x - frame.minX) / frame.width, y: (point.y - frame.minY) / frame.height),
            point: CGPoint(x: point.x, y: point.y - contentOffset.y))
    }

    private func show(_ zoom: Zoom) {
        guard let anchor = grid.anchor else { return }
        grid.zoom = zoom
        grid.invalidateLayout()
        contentOffset.y = grid.geometry.scrolled(zoom, anchor)
        layoutIfNeeded()
        for case let tile as PhotoTile in visibleCells { tile.zoom = zoom }
    }

    private func glide(to level: ZoomLevel) {
        let from = grid.zoom.blend(grid.geometry.tileWidth)
        if UIAccessibility.isReduceMotionEnabled || from == grid.geometry.tileWidth(level) {
            show(Zoom(level))
            finishZoom(at: level)
            return
        }
        let link = CADisplayLink(target: self, selector: #selector(glideStep))
        glide = Glide(link: link, start: CACurrentMediaTime(), from: from, to: level)
        link.add(to: .main, forMode: .common)
    }

    @objc private func glideStep() {
        guard let glide else { return }
        let time = min(1, (CACurrentMediaTime() - glide.start) / 0.28)
        guard time < 1 else {
            stopGliding()
            show(Zoom(glide.to))
            finishZoom(at: glide.to)
            return
        }
        let eased = 1 - pow(1 - time, 3)
        let end = grid.geometry.tileWidth(glide.to)
        show(grid.geometry.zoom(tileWidth: glide.from + (end - glide.from) * eased))
    }

    private func stopGliding() {
        // Also frees this view, which the link holds on to.
        glide?.link.invalidate()
        glide = nil
    }

    private func finishZoom(at level: ZoomLevel) {
        grid.anchor = nil
        grid.invalidateLayout()
        if level != self.level {
            self.level = level
            onZoom(level)
        }
        reportPosition()
    }
}

extension PhotoGridUIView: UICollectionViewDataSource, UICollectionViewDelegate {
    /// One for each of the two grids seen while zooming. Otherwise only the first is laid out.
    func numberOfSections(in _: UICollectionView) -> Int { 2 }

    func collectionView(_: UICollectionView, numberOfItemsInSection _: Int) -> Int { items.count }

    func collectionView(
        _: UICollectionView, cellForItemAt indexPath: IndexPath
    ) -> UICollectionViewCell {
        let cell = dequeueReusableCell(withReuseIdentifier: PhotoTile.reuseID, for: indexPath)
        guard let tile = cell as? PhotoTile else { return cell }
        tile.zoom = grid.zoom
        tile.show(items[indexPath.item])
        tile.accessibilityCustomActions = [
            UIAccessibilityCustomAction(name: "Zoom in") { [weak self] _ in
                self.map { $0.zoom(to: $0.level.closer) } ?? false
            },
            UIAccessibilityCustomAction(name: "Zoom out") { [weak self] _ in
                self.map { $0.zoom(to: $0.level.further) } ?? false
            },
        ]
        return tile
    }

    func collectionView(
        _: UICollectionView, willDisplay cell: UICollectionViewCell, forItemAt _: IndexPath
    ) {
        // It may have been prepared before the last zoom.
        (cell as? PhotoTile)?.zoom = grid.zoom
    }

    func collectionView(_: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        deselectItem(at: indexPath, animated: false)
        onTap(items[indexPath.item])
    }
}

private final class PhotoGridLayout: UICollectionViewLayout {
    var zoom: Zoom
    var top: CGFloat = 0
    var bottom: CGFloat = 0
    /// Set while zooming.
    var anchor: PinchAnchor?

    var geometry: PhotoGridGeometry {
        PhotoGridGeometry(
            screen: collectionView?.bounds.size ?? .zero,
            count: collectionView?.numberOfItems(inSection: 0) ?? 0,
            top: top, bottom: bottom)
    }

    private var tiles: [IndexPath: UICollectionViewLayoutAttributes] = [:]
    private var contentSize = CGSize.zero

    init(zoom: Zoom) {
        self.zoom = zoom
        super.init()
    }

    required init?(coder: NSCoder) { fatalError("Not used") }

    override func prepare() {
        let geometry = geometry
        contentSize = CGSize(width: geometry.screen.width, height: zoom.blend(geometry.height))
        tiles = [:]
        // The further grid is on top: it fades in, then the closer one fades out behind it.
        add(0, zoom.closer, alpha: min(1, 2 * (1 - zoom.progress)), geometry)
        if zoom.closer != zoom.further {
            add(1, zoom.further, alpha: min(1, 2 * zoom.progress), geometry)
        }
    }

    private func add(
        _ section: Int, _ level: ZoomLevel, alpha: CGFloat, _ geometry: PhotoGridGeometry
    ) {
        for index in 0..<geometry.count {
            let tile = UICollectionViewLayoutAttributes(forCellWith: [section, index])
            tile.frame =
                if let anchor { geometry.frame(index, level, zoom, anchor) }
                else { geometry.frame(index, level) }
            tile.alpha = alpha
            tile.zIndex = section
            tiles[tile.indexPath] = tile
        }
    }

    override var collectionViewContentSize: CGSize { contentSize }

    override func layoutAttributesForElements(
        in rect: CGRect
    ) -> [UICollectionViewLayoutAttributes]? {
        tiles.values.filter { $0.frame.intersects(rect) }
    }

    override func layoutAttributesForItem(
        at indexPath: IndexPath
    ) -> UICollectionViewLayoutAttributes? {
        tiles[indexPath]
    }

    override func shouldInvalidateLayout(forBoundsChange newBounds: CGRect) -> Bool {
        newBounds.size != collectionView?.bounds.size
    }
}
