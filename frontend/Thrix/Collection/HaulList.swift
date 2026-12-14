import SwiftUI

/// The collection's Hauls view: a card for each haul, newest first, under month headings.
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
    @State private var scrolled: CGFloat = 0
    /// Whether each card that has been laid out is scrolled up under the month heading, or
    /// past it. A card added above while scrolled down isn't laid out, so isn't counted.
    @State private var passedTop: [UUID: Bool] = [:]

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
                        }
                    }
                    .coordinateSpace(.named(Self.space))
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

    private func cards(cover: CGFloat) -> some View {
        LazyVStack(spacing: 10) {
            ForEach(hauls) { row in
                HaulCard(row: row, today: today, photo: photo) { onOpen(row.haul) }
                    .onGeometryChange(for: Bool.self) {
                        $0.frame(in: .named(Self.space)).maxY <= cover
                    } action: { passedTop[row.id] = $0 }
            }
        }
        .padding(.horizontal, 20)
    }

    /// The first card that can be seen below the month heading.
    private var topHaul: RecentHaul? {
        hauls.first { passedTop[$0.id] == false } ?? hauls.first
    }
}

/// One haul: its name, when it was and how many items it has, then up to three of their
/// photos.
private struct HaulCard: View {
    let row: RecentHaul
    let today: HaulDate
    let photo: (Item) async -> UIImage?
    let onOpen: () -> Void

    var body: some View {
        Button(action: onOpen) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    HaulLines(name: row.haul.name, detail: row.haul.summary(today: today))
                    Image(systemName: "chevron.right")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Color.muted)
                }
                .padding(.horizontal, 4)
                HStack(spacing: 8) {
                    ForEach(0..<RecentHaul.shownCount, id: \.self) { index in
                        if index < row.firstItems.count {
                            HaulCardPhoto(item: row.firstItems[index], photo: photo)
                        } else {
                            Color.clear
                        }
                    }
                }
                .frame(height: 100)
            }
            .padding(14)
            .card()
            .shadow(color: .black.opacity(0.06), radius: 5, y: 2)
            .contentShape(.rect(cornerRadius: 28))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(row.spokenLabel(today: today))
        .accessibilityAddTraits(.isButton)
    }
}

/// An item's main photo on a haul card, blank until it's on the phone.
private struct HaulCardPhoto: View {
    let item: Item
    let photo: (Item) async -> UIImage?

    var body: some View {
        ItemPhoto(item: item, photo: photo)
            .clipShape(.rect(cornerRadius: 18))
            .overlay(alignment: .topTrailing) {
                if item.isPrettifying { PrettifyBadge().padding(8) }
            }
    }
}

/// A spinning badge on a photo being prettified.
private struct PrettifyBadge: View {
    var body: some View {
        ProgressView()
            .tint(.white)
            .scaleEffect(0.55)
            .frame(width: 22, height: 22)
            .background(Color.ink, in: .circle)
            .overlay(Circle().strokeBorder(.white, lineWidth: 2))
    }
}
