import SwiftUI

/// A tapped pin's place and its hauls, newest first, over the nav bar. Fits its rows up to
/// `maxHeight`, then they scroll. Swiping it down closes it.
struct PlaceSheet: View {
    let pin: MapPin
    let today: HaulDate
    let maxHeight: CGFloat
    let photo: (Item) async -> UIImage?
    let onOpen: (Haul) -> Void
    let onClose: () -> Void

    /// How tall the rows are together, to fit the sheet to them.
    @State private var rowsHeight: CGFloat = 0
    /// How far it's been dragged down.
    @State private var dragged: CGFloat = 0

    /// Room for the grab bar and the header, which don't scroll.
    private static let headerHeight: CGFloat = 100

    /// How far above the sheet a pin's point sits, once the map has slid up for it.
    static let pinGap: CGFloat = 24

    /// How far to slide the map up, in points, so a pin whose point is at `pin` sits just
    /// above a sheet whose top is at `sheetTop`. 0 if it's clear of it already.
    static func slide(pinAt pin: CGFloat, sheetTop: CGFloat) -> CGFloat {
        max(0, pin - (sheetTop - pinGap))
    }

    var body: some View {
        VStack(spacing: 0) {
            Capsule()
                .fill(Color.off)
                .frame(width: 40, height: 5)
                .padding(.bottom, 16)
                .accessibilityHidden(true)
            header
                .padding(.bottom, 6)
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(pin.hauls) { row in
                        MapHaulRow(row: row, today: today, photo: photo) { onOpen(row.haul) }
                    }
                }
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { rowsHeight = $0 }
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(height: min(rowsHeight, max(maxHeight - Self.headerHeight, 76)))
        }
        .padding(.top, 12)
        .padding(.horizontal, 20)
        .padding(.bottom, 34)
        .frame(maxWidth: .infinity)
        .background {
            UnevenRoundedRectangle(topLeadingRadius: 34, topTrailingRadius: 34)
                .fill(.white)
                .shadow(color: .black.opacity(0.1), radius: 15, y: -8)
                .ignoresSafeArea(edges: .bottom)
        }
        .offset(y: dragged)
        .gesture(swipeDown)
        .foregroundStyle(Color.ink)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(pin.place.name)
        .accessibilityAction(.escape, onClose)
    }

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: "mappin")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 40, height: 40)
                .background(Color.ink, in: .circle)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(pin.place.name)
                    .font(.manrope(18, .bold))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .accessibilityAddTraits(.isHeader)
                Text(pin.header)
                    .font(.manrope(13, .medium))
                    .foregroundStyle(Color.muted)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(Color.ink)
                    .frame(width: 40, height: 40)
                    .background(Color(white: 0.945), in: .circle)
                    .frame(width: 44, height: 44)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close")
        }
    }

    private var swipeDown: some Gesture {
        DragGesture(minimumDistance: 10)
            .onChanged { dragged = max(0, $0.translation.height) }
            .onEnded { drag in
                if drag.translation.height > 80 || drag.predictedEndTranslation.height > 200 {
                    onClose()
                }
                withAnimation(.snappy) { dragged = 0 }
            }
    }
}

/// One haul at a place: its date, how many items, its first three photos and a chevron.
private struct MapHaulRow: View {
    let row: RecentHaul
    let today: HaulDate
    let photo: (Item) async -> UIImage?
    let onOpen: () -> Void

    var body: some View {
        Button(action: onOpen) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(row.haul.date.label(today: today))
                        .font(.manrope(15, .bold))
                        .lineLimit(1)
                    Text(row.itemsLine)
                        .font(.manrope(13, .medium))
                        .foregroundStyle(Color.muted)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 6) {
                    ForEach(row.firstItems) { item in
                        ItemPhoto(item: item, photo: photo)
                            .frame(width: 52, height: 52)
                            .clipShape(.rect(cornerRadius: 14))
                            .overlay(alignment: .topTrailing) {
                                if item.isPrettifying { PrettifyBadge(size: 18).padding(5) }
                            }
                    }
                }
                Image(systemName: "chevron.right")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color.muted)
            }
            .padding(.vertical, 12)
            .frame(minHeight: 76)
            .overlay(alignment: .top) { Color.hairline.frame(height: 1) }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(row.spokenOnMap(today: today))
        .accessibilityAddTraits(.isButton)
    }
}
