import SwiftUI

/// The collection's Hauls view: a card for each haul, newest first, under month headings.
/// It pinches between three sizes.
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
    /// How far the fingers have pinched, which the cards follow a little until they let go.
    @GestureState private var pinch = Pinch()

    /// Where the cards are measured from: the list's own frame, which doesn't scroll.
    private static var space: String { "HaulList" }
    /// The top of the list, to jump back to.
    private static var start: String { "start" }

    var body: some View {
        GeometryReader { screen in
            let safe = screen.safeAreaInsets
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
                                .scaleEffect(pinch.hint, anchor: pinch.anchor)
                        }
                    }
                    .coordinateSpace(.named(Self.space))
                    .simultaneousGesture(pinchGesture(height: screen.size.height, scroller))
                    .ignoresSafeArea()
                    .onChange(of: jumpToTopCount) {
                        withAnimation(reduceMotion ? nil : .default) {
                            scroller.scrollTo(Self.start, anchor: .top)
                        }
                    }
                }
                chrome(scrolled, topHaul.map { HaulMonth(containing: $0.haul.date).title })
            }
        }
    }

    // MARK: Cards

    @ViewBuilder
    private func cards(cover: CGFloat) -> some View {
        Group {
            switch zoom {
            case .mosaic:
                LazyVStack(spacing: 12) {
                    ForEach(hauls) { row in
                        HaulMosaicCard(row: row, today: today, photo: photo) { onOpen(row.haul) }
                            .modifier(placed(row, cover: cover))
                    }
                }
            case .pairs:
                let column = GridItem(.flexible(), spacing: 10, alignment: .top)
                LazyVGrid(columns: [column, column], spacing: 10) {
                    ForEach(hauls) { row in
                        HaulPairCard(row: row, today: today, photo: photo) { onOpen(row.haul) }
                            .modifier(placed(row, cover: cover))
                    }
                }
            case .list:
                LazyVStack(spacing: 14) {
                    ForEach(months, id: \.first?.id) { rows in
                        HaulListBlock(rows: rows) { row in
                            HaulListRow(row: row, today: today, photo: photo) { onOpen(row.haul) }
                                .modifier(placed(row, cover: cover))
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 20)
        .transition(.opacity)
    }

    /// The hauls in each month, newest first.
    private var months: [[RecentHaul]] {
        var months: [[RecentHaul]] = []
        for row in hauls {
            let month = HaulMonth(containing: row.haul.date)
            if let last = months.last?.last, HaulMonth(containing: last.haul.date) == month {
                months[months.count - 1].append(row)
            } else {
                months.append([row])
            }
        }
        return months
    }

    private func placed(_ row: RecentHaul, cover: CGFloat) -> HaulPlace {
        HaulPlace(id: row.id, cover: cover, space: Self.space, frames: frames) { passedTop[row.id] = $0 }
    }

    /// The first card that can be seen below the month heading.
    private var topHaul: RecentHaul? {
        hauls.first { passedTop[$0.id] == false } ?? hauls.first
    }

    // MARK: Zooming

    private func pinchGesture(height: CGFloat, _ scroller: ScrollViewProxy) -> some Gesture {
        MagnifyGesture()
            .updating($pinch) { value, pinch, _ in
                pinch = Pinch(scale: value.magnification, anchor: value.startAnchor)
            }
            .onEnded { value in
                let next = zoom.pinched(value.magnification)
                guard next != zoom else { return }
                zoom(to: next, around: value.startLocation, height: height, scroller)
            }
    }

    /// Snaps to another size, keeping the haul under the fingers where it was on the screen.
    private func zoom(to next: HaulZoom, around point: CGPoint, height: CGFloat, _ scroller: ScrollViewProxy) {
        let pinched = frames.haul(at: point, in: hauls)
        let place = UnitPoint(x: 0.5, y: min(0.9, max(0.1, point.y / max(1, height))))
        // The cards are laid out afresh, so what was known about them no longer holds.
        passedTop = [:]
        frames.byID = [:]
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.25)) {
            zoom = next
            if let pinched { scroller.scrollTo(pinched, anchor: place) }
        }
    }
}

/// How far the fingers have pinched so far.
private struct Pinch {
    var scale: CGFloat = 1
    var anchor: UnitPoint = .center

    /// A small scale the cards follow, to show the pinch is felt before they let go.
    var hint: CGFloat { min(1.04, max(0.96, 1 + (scale - 1) * 0.15)) }
}

/// Where each card is on the screen. Not watched by SwiftUI, as it changes with every scroll.
@MainActor
private final class CardFrames {
    var byID: [UUID: CGRect] = [:]

    /// The haul under this point on the screen, or the closest one to it.
    func haul(at point: CGPoint, in hauls: [RecentHaul]) -> UUID? {
        let laidOut = hauls.compactMap { row in byID[row.id].map { (row.id, $0) } }
        if let under = laidOut.first(where: { $0.1.contains(point) }) { return under.0 }
        func distance(_ frame: CGRect) -> CGFloat {
            hypot(max(frame.minX - point.x, 0, point.x - frame.maxX), max(frame.minY - point.y, 0, point.y - frame.maxY))
        }
        return laidOut.min { distance($0.1) < distance($1.1) }?.0
    }
}

/// Keeps track of where a card is, and lets the list scroll to it.
private struct HaulPlace: ViewModifier {
    let id: UUID
    let cover: CGFloat
    let space: String
    let frames: CardFrames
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
