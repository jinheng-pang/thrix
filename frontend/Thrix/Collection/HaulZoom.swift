import CoreGraphics

/// How big the Hauls view's cards are. Pinching in shows more hauls; pinching out goes back.
/// The cards grow or shrink with the fingers, then switch to the next size as soon as the
/// pinch goes far enough, without waiting for the fingers to lift.
enum HaulZoom: Int, CaseIterable {
    /// One haul per row, with a mosaic of its first photos. The default.
    case mosaic = 1
    /// Two hauls per row, each with its first photo.
    case pairs = 2
    /// A compact list, a month in each block.
    case list = 3

    /// Where it's remembered, apart from the Items grid's zoom.
    static let savedKey = "haulsZoom"

    /// How far the fingers must pinch to change size: the pinch's scale below 1 / this to
    /// pinch in, or above this to pinch out.
    private static let threshold: CGFloat = 1.2

    /// The size after a pinch of this scale, which is below 1 when the fingers come together.
    /// It stops at both ends.
    func pinched(_ scale: CGFloat) -> HaulZoom {
        if scale < 1 / Self.threshold { return further ?? self }
        if scale > Self.threshold { return closer ?? self }
        return self
    }

    /// How much bigger to draw the cards while the fingers pinch by this scale, before the size
    /// changes. They follow the fingers part of the way, and only stretch a little at either end.
    func shownScale(_ scale: CGFloat) -> CGFloat {
        let stretch = scale - 1
        let hasNext = stretch < 0 ? further != nil : closer != nil
        if hasNext { return 1 + stretch / 2 }
        return 1 + 0.1 * stretch / (1 + abs(stretch))
    }

    /// The items whose photos a haul's card shows at this size: the mosaic shows its first
    /// three, and the others its first alone.
    func shownItems(of row: RecentHaul) -> [Item] {
        self == .mosaic ? row.firstItems : Array(row.firstItems.prefix(1))
    }

    /// Showing more hauls.
    private var further: HaulZoom? { HaulZoom(rawValue: rawValue + 1) }
    /// Showing fewer, bigger hauls.
    private var closer: HaulZoom? { HaulZoom(rawValue: rawValue - 1) }
}
