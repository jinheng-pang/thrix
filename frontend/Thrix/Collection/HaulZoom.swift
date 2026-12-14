import CoreGraphics

/// How big the Hauls view's cards are. Pinching in shows more hauls; pinching out goes back.
/// It snaps from one size to the next, rather than blending as the Items grid does.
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

    /// Showing more hauls.
    private var further: HaulZoom? { HaulZoom(rawValue: rawValue + 1) }
    /// Showing fewer, bigger hauls.
    private var closer: HaulZoom? { HaulZoom(rawValue: rawValue - 1) }
}
