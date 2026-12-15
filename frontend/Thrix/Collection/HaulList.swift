import SwiftUI

/// The collection's Hauls view: a card for each haul, newest first, under month headings.
/// It pinches between three sizes: the cards follow the fingers, and the size changes as soon
/// as the pinch goes far enough.
struct HaulList<Chrome: View>: View {
    let hauls: [RecentHaul]
    let today: HaulDate
    let photo: (Item) async -> UIImage?
    /// Goes up each time the list should jump to the top.
    let jumpToTopCount: Int
    let onOpen: (Haul) -> Void
    /// What floats over the list, given how far it has scrolled and the month of the top card.
    @ViewBuilder let chrome: (_ scrolled: CGFloat, _ month: String?) -> Chrome
    /// The space the chrome takes above the first card, below the safe area, and the part of
    /// it that still covers the cards after scrolling.
    let top: CGFloat
    let topCover: CGFloat

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(HaulZoom.savedKey) private var zoom = HaulZoom.mosaic
    @State private var scrolled: CGFloat = 0
    /// Whether each card that has been laid out is scrolled up under the month heading, or
    /// past it. A card added above while scrolled down isn't laid out, so isn't counted.
    @State private var passedTop: [UUID: Bool] = [:]
    /// Where each card that has been laid out is, to find the one under the fingers.
    @State private var frames = CardFrames()
    @GestureState private var isPinching = false
    /// The haul the fingers came down on, in the pinch going on now.
    @State private var pinched: PinchedHaul?
    /// The haul to bring back under the fingers, once the new size is laid out.
    @State private var keeping: PinchedHaul?
    /// The pinch's scale when the size last changed, so the next change is measured from there.
    @State private var pinchBase: CGFloat = 1
    /// How much bigger the cards are drawn while pinching, and the point they grow from.
    @State private var pinchScale: CGFloat = 1
    @State private var pinchAnchor = UnitPoint.center
    /// Whether the last change showed more hauls, so the new size settles in the same direction.
    @State private var zoomedFurther = true

    /// Where the cards are measured from: the list's own frame, which doesn't scroll.
    private static var space: String { "HaulList" }
    /// The top of the list, to jump back to.
    private static var start: String { "start" }

    var body: some View {
        GeometryReader { screen in
            let safe = screen.safeAreaInsets
            // The list goes under the safe area, so this is its full height.
            let height = screen.size.height + safe.top + safe.bottom
            ZStack(alignment: .topLeading) {
                ScrollViewReader { scroller in
                    ScrollView {
                        VStack(spacing: 0) {
                            Color.clear
                                .frame(height: 0)
                                .id(Self.start)
                                .onGeometryChange(for: CGFloat.self) {
                                    -$0.frame(in: .named(Self.space)).minY
                                } action: { scrolled = $0 }
                            cards(cover: safe.top + topCover)
                                .padding(.top, safe.top + top)
                                .padding(.bottom, safe.bottom + 14)
                        }
                    }
                    .coordinateSpace(.named(Self.space))
                    .scrollDisabled(pinched != nil)
                    .modifier(SettleIn(
                        zoom: zoom, further: zoomedFurther, anchor: pinchAnchor, reduceMotion: reduceMotion))
                    .scaleEffect(pinchScale, anchor: pinchAnchor)
                    .simultaneousGesture(pinchGesture(size: CGSize(width: screen.size.width, height: height)))
                    .ignoresSafeArea()
                    .onChange(of: jumpToTopCount) {
                        withAnimation(reduceMotion ? nil : .default) {
                            scroller.scrollTo(Self.start, anchor: .top)
                        }
                    }
                    .onChange(of: zoom) {
                        guard let keeping else { return }
                        scroller.scrollTo(keeping.id, anchor: keeping.anchor)
                        self.keeping = nil
                    }
                    .onChange(of: isPinching) {
                        if !isPinching { endPinch() }
                    }
                }
                chrome(scrolled, topHaul.map { HaulMonth(containing: $0.haul.date).title })
            }
        }
    }

    // MARK: Cards

    private func cards(cover: CGFloat) -> some View {
        Group {
            switch zoom {
            case .mosaic:
                LazyVStack(spacing: 12) {
                    ForEach(hauls) { row in
                        HaulMosaicCard(row: row, today: today, photo: photo) { onOpen(row.haul) }
                            .modifier(tracked(row, cover: cover))
                    }
                }
            case .pairs:
                let column = GridItem(.flexible(), spacing: 10, alignment: .top)
                LazyVGrid(columns: [column, column], spacing: 10) {
                    ForEach(hauls) { row in
                        HaulPairCard(row: row, today: today, photo: photo) { onOpen(row.haul) }
                            .modifier(tracked(row, cover: cover))
                    }
                }
            case .list:
                // Each row is its own part of the stack, so the list can scroll to any of them.
                LazyVStack(spacing: 0) {
                    ForEach(Array(hauls.enumerated()), id: \.element.id) { index, row in
                        HaulListRow(row: row, today: today, photo: photo) { onOpen(row.haul) }
                            .inMonthBlock(
                                isFirst: !isSameMonth(index, index - 1), isLast: !isSameMonth(index, index + 1))
                            .modifier(tracked(row, cover: cover))
                    }
                }
            }
        }
        .padding(.horizontal, 20)
    }

    /// Whether the hauls at these two places in the list are from the same month.
    private func isSameMonth(_ index: Int, _ other: Int) -> Bool {
        guard hauls.indices.contains(other) else { return false }
        return HaulMonth(containing: hauls[index].haul.date) == HaulMonth(containing: hauls[other].haul.date)
    }

    /// Keeps track of where this card is.
    private func tracked(_ row: RecentHaul, cover: CGFloat) -> HaulTracking {
        HaulTracking(id: row.id, cover: cover, space: Self.space, frames: frames) { passedTop[row.id] = $0 }
    }

    /// The first card that can be seen below the month heading.
    private var topHaul: RecentHaul? {
        hauls.first { passedTop[$0.id] == false } ?? hauls.first
    }

    // MARK: Zooming

    /// Pinching in or out. The cards follow the fingers, and the size changes as soon as the
    /// pinch goes far enough, so one pinch can go through more than one size.
    private func pinchGesture(size: CGSize) -> some Gesture {
        MagnifyGesture()
            .updating($isPinching) { _, isPinching, _ in isPinching = true }
            .onChanged { value in
                if pinched == nil { startPinch(at: value.startLocation, size: size) }
                follow(value.magnification)
            }
    }

    /// Holds on to what the fingers came down on, and where, so the cards grow from there.
    private func startPinch(at fingers: CGPoint, size: CGSize) {
        guard let id = frames.haul(at: fingers, in: hauls) else { return }
        let down = min(0.9, max(0.1, fingers.y / max(1, size.height)))
        pinched = PinchedHaul(id: id, anchor: UnitPoint(x: 0.5, y: down))
        pinchBase = 1
        pinchAnchor = UnitPoint(
            x: min(1, max(0, fingers.x / max(1, size.width))),
            y: min(1, max(0, fingers.y / max(1, size.height))))
    }

    /// Grows or shrinks the cards with the fingers, or changes the size once they've gone far enough.
    private func follow(_ magnification: CGFloat) {
        guard pinched != nil else { return }
        let scale = magnification / pinchBase
        let next = zoom.pinched(scale)
        guard next != zoom else {
            pinchScale = zoom.shownScale(scale)
            return
        }
        pinchBase = magnification
        pinchScale = 1
        zoom(to: next)
    }

    /// Lets the cards spring back to their size.
    private func endPinch() {
        pinched = nil
        pinchBase = 1
        withAnimation(reduceMotion ? nil : .spring(duration: 0.3)) { pinchScale = 1 }
    }

    /// Changes to another size, keeping the pinched haul where the fingers were.
    private func zoom(to next: HaulZoom) {
        // The cards are laid out afresh, so what was known about them no longer holds.
        passedTop = [:]
        frames.byID = [:]
        keeping = pinched
        zoomedFurther = next.rawValue > zoom.rawValue
        zoom = next
    }
}

/// Brings in a new size: it fades in, and finishes growing or shrinking the way the fingers
/// were going, so it carries on from the pinch rather than popping in.
private struct SettleIn: ViewModifier {
    let zoom: HaulZoom
    /// Whether the new size shows more hauls, so its cards start a little bigger and shrink.
    let further: Bool
    let anchor: UnitPoint
    let reduceMotion: Bool

    private struct Look {
        var opacity: CGFloat = 1
        var scale: CGFloat = 1
    }

    func body(content: Content) -> some View {
        let anchor = anchor
        let start = Look(opacity: reduceMotion ? 1 : 0.3, scale: reduceMotion ? 1 : further ? 1.08 : 0.93)
        let duration: TimeInterval = reduceMotion ? 0 : 0.3
        return content.keyframeAnimator(initialValue: Look(), trigger: zoom) { list, look in
            list
                .opacity(look.opacity)
                .scaleEffect(look.scale, anchor: anchor)
        } keyframes: { _ in
            KeyframeTrack(\.opacity) {
                MoveKeyframe(start.opacity)
                CubicKeyframe(1, duration: duration * 0.7)
            }
            KeyframeTrack(\.scale) {
                MoveKeyframe(start.scale)
                SpringKeyframe(1, duration: duration, spring: .smooth)
            }
        }
    }
}

/// A haul the fingers came down on, and how far down the screen they were.
private struct PinchedHaul: Equatable {
    let id: UUID
    let anchor: UnitPoint
}

/// Where each card is on the screen. Not watched by SwiftUI, as it changes with every scroll.
@MainActor
private final class CardFrames {
    /// Each card's frame, by its haul's ID.
    var byID: [UUID: CGRect] = [:]

    /// The haul under this point on the screen, or the closest one to it.
    func haul(at point: CGPoint, in hauls: [RecentHaul]) -> UUID? {
        let laidOut = hauls.compactMap { row in byID[row.id].map { (id: row.id, frame: $0) } }
        if let under = laidOut.first(where: { $0.frame.contains(point) }) { return under.id }
        func distance(_ frame: CGRect) -> CGFloat {
            hypot(
                max(frame.minX - point.x, 0, point.x - frame.maxX),
                max(frame.minY - point.y, 0, point.y - frame.maxY))
        }
        return laidOut.min { distance($0.frame) < distance($1.frame) }?.id
    }
}

/// Keeps track of where a card is, and lets the list scroll to it.
private struct HaulTracking: ViewModifier {
    /// Its haul's ID.
    let id: UUID
    /// How far down the month heading covers the cards.
    let cover: CGFloat
    /// The list's coordinate space, which doesn't scroll.
    let space: String
    let frames: CardFrames
    /// Told whether the card is scrolled up under the month heading, or past it.
    let onPassedTop: (Bool) -> Void

    func body(content: Content) -> some View {
        content
            .id(id)
            .onGeometryChange(for: CGRect.self) {
                $0.frame(in: .named(space))
            } action: { frames.byID[id] = $0 }
            .onGeometryChange(for: Bool.self) {
                $0.frame(in: .named(space)).maxY <= cover
            } action: { onPassedTop($0) }
    }
}
