import SwiftUI

/// One haul per row: a mosaic of its first photos, then its name and details.
struct HaulMosaicCard: View {
    let row: RecentHaul
    let today: HaulDate
    let photo: (Item) async -> UIImage?
    let onOpen: () -> Void

    var body: some View {
        Button(action: onOpen) {
            VStack(alignment: .leading, spacing: 0) {
                HaulMosaicPhotos(mosaic: row.mosaic, photo: photo)
                    .frame(height: 220)
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(row.haul.name)
                            .font(.manrope(17, .bold))
                            .lineLimit(1)
                        HaulDetail(haul: row.haul, today: today)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    HaulChevron()
                }
                .padding(.horizontal, 10)
                .padding(.top, 12)
                .padding(.bottom, 8)
            }
            .padding(8)
            .card()
            .haulShadow()
            .contentShape(.rect(cornerRadius: 28))
        }
        .buttonStyle(.plain)
        .haulAccessibility(row.spokenLabel(today: today, zoom: .mosaic))
    }
}

/// 1 photo fills it, 2 sit side by side, and 3 show one big photo with two stacked beside it.
private struct HaulMosaicPhotos: View {
    let mosaic: HaulMosaic
    let photo: (Item) async -> UIImage?

    private static let gap: CGFloat = 6

    var body: some View {
        let items = mosaic.items
        GeometryReader { space in
            HStack(spacing: Self.gap) {
                if items.count >= 3 {
                    tile(items[0])
                        .frame(width: (space.size.width - Self.gap) * 2 / 3)
                    VStack(spacing: Self.gap) {
                        tile(items[1])
                        tile(items[2], more: mosaic.more)
                    }
                } else if items.isEmpty {
                    Color.blank.clipShape(.rect(cornerRadius: 20))
                } else {
                    ForEach(items) { tile($0) }
                }
            }
        }
    }

    private func tile(_ item: Item, more: Int = 0) -> some View {
        HaulPhoto(item: item, photo: photo, cornerRadius: 20, badgeSize: 24, badgeInset: 8)
            .overlay {
                if more > 0 {
                    Color.ink.opacity(0.45)
                        .clipShape(.rect(cornerRadius: 20))
                    Text("+\(more)")
                        .font(.manrope(20, .bold))
                        .foregroundStyle(.white)
                }
            }
    }
}

/// Two hauls per row: its first photo, with how many items it has, then its name and date.
struct HaulPairCard: View {
    let row: RecentHaul
    let today: HaulDate
    let photo: (Item) async -> UIImage?
    let onOpen: () -> Void

    var body: some View {
        Button(action: onOpen) {
            VStack(alignment: .leading, spacing: 0) {
                Color.clear
                    .aspectRatio(PhotoGridGeometry.photoShape, contentMode: .fit)
                    .overlay {
                        HaulPhoto(item: row.newest, photo: photo, cornerRadius: 18, badgeSize: 24, badgeInset: 8)
                    }
                    .overlay(alignment: .bottomLeading) { count.padding(8) }
                VStack(alignment: .leading, spacing: 2) {
                    Text(row.haul.name)
                        .font(.manrope(14, .bold))
                        .lineLimit(1)
                    Text(row.haul.date.label(today: today))
                        .font(.manrope(12, .medium))
                        .foregroundStyle(Color.muted)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 6)
                .padding(.top, 9)
                .padding(.bottom, 5)
            }
            .padding(6)
            .background(.white, in: .rect(cornerRadius: 24))
            .overlay(RoundedRectangle(cornerRadius: 24).strokeBorder(.black.opacity(0.05)))
            .haulShadow()
            .contentShape(.rect(cornerRadius: 24))
        }
        .buttonStyle(.plain)
        .haulAccessibility(row.spokenLabel(today: today, zoom: .pairs))
    }

    private var count: some View {
        Text(counted(row.haul.itemCount, "item"))
            .font(.manrope(11, .bold))
            .foregroundStyle(Color.ink)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(.white.opacity(0.92), in: .capsule)
    }
}

extension View {
    /// A row's part of its month's white block in the compact list: the block's top and
    /// bottom are the first and last rows of the month, with a thin line between rows.
    func inMonthBlock(isFirst: Bool, isLast: Bool) -> some View {
        let corner: CGFloat = 24
        return overlay(alignment: .top) {
            if !isFirst { Color.hairline.frame(height: 1) }
        }
        .padding(.horizontal, 12)
        .padding(.top, isFirst ? 4 : 0)
        .padding(.bottom, isLast ? 4 : 0)
        .background {
            UnevenRoundedRectangle(
                topLeadingRadius: isFirst ? corner : 0, bottomLeadingRadius: isLast ? corner : 0,
                bottomTrailingRadius: isLast ? corner : 0, topTrailingRadius: isFirst ? corner : 0
            )
            .fill(.white)
            .haulShadow()
        }
        .padding(.bottom, isLast ? 14 : 0)
    }
}

/// A row in the compact list: a small photo, the name and details, and a chevron.
struct HaulListRow: View {
    let row: RecentHaul
    let today: HaulDate
    let photo: (Item) async -> UIImage?
    let onOpen: () -> Void

    var body: some View {
        Button(action: onOpen) {
            HStack(spacing: 12) {
                HaulPhoto(item: row.newest, photo: photo, cornerRadius: 14, badgeSize: 18, badgeInset: 4)
                    .frame(width: 52, height: 52)
                VStack(alignment: .leading, spacing: 3) {
                    Text(row.haul.name)
                        .font(.manrope(15, .bold))
                        .lineLimit(1)
                    HaulDetail(haul: row.haul, today: today)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                HaulChevron()
            }
            .frame(minHeight: 68)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .haulAccessibility(row.spokenLabel(today: today, zoom: .list))
    }
}

/// Such as "📍 Brunswick · Today · 8 items", with no pin if there's no area.
private struct HaulDetail: View {
    let haul: Haul
    let today: HaulDate

    var body: some View {
        HStack(spacing: 5) {
            if haul.area != nil {
                Image(systemName: "mappin")
                    .font(.system(size: 11, weight: .bold))
            }
            Text(haul.summaryWithArea(today: today))
                .lineLimit(1)
        }
        .font(.manrope(13, .medium))
        .foregroundStyle(Color.muted)
    }
}

/// An item's main photo on a haul card, blank until it's on the phone, with a spinner while
/// it's being prettified.
private struct HaulPhoto: View {
    let item: Item?
    let photo: (Item) async -> UIImage?
    let cornerRadius: CGFloat
    let badgeSize: CGFloat
    let badgeInset: CGFloat

    var body: some View {
        ItemPhoto(item: item, photo: photo)
            .clipShape(.rect(cornerRadius: cornerRadius))
            .overlay(alignment: .topTrailing) {
                if item?.isPrettifying == true { PrettifyBadge(size: badgeSize).padding(badgeInset) }
            }
    }
}

/// Shows that tapping opens the haul.
private struct HaulChevron: View {
    var body: some View {
        Image(systemName: "chevron.right")
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(Color.muted)
    }
}

extension View {
    /// The soft shadow under the Hauls view's cards.
    fileprivate func haulShadow() -> some View {
        shadow(color: .black.opacity(0.06), radius: 5, y: 2)
    }

    /// Reads a haul as one button, at every size.
    fileprivate func haulAccessibility(_ label: String) -> some View {
        accessibilityElement(children: .ignore)
            .accessibilityLabel(label)
            .accessibilityAddTraits(.isButton)
    }
}
