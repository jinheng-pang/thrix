import SwiftUI

/// Where a haul is picked, or a new one is started: "Add to a haul" on the upload page.
/// Edit item uses it too, with its own title and a "Now in" marker on the item's haul.
struct HaulSheet: View {
    let title: String
    /// Newest first. An unsaved new haul, if there is one, comes first.
    let hauls: [RecentHaul]
    /// The new haul being made, while it's the one chosen. It isn't saved yet.
    var newHaul: Haul?
    /// The haul that's ticked.
    let chosen: UUID?
    /// The haul the item is in now, if that's worth saying.
    var nowIn: UUID?
    let photo: (Item) async -> UIImage?
    let onNew: () -> Void
    let onPick: (Haul) -> Void

    @State private var height: CGFloat = 300
    private let today = HaulDate(.now)

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text(title)
                    .font(.title20)
                    .frame(maxWidth: .infinity)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.bottom, 12)
                newHaulRow
                if newHaul != nil || !hauls.isEmpty {
                    Text("Recent hauls")
                        .font(.manrope(12, .bold))
                        .kerning(0.96)
                        .textCase(.uppercase)
                        .foregroundStyle(Color.muted)
                        .padding(.top, 14)
                        .padding(.bottom, 2)
                        .accessibilityAddTraits(.isHeader)
                    list
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 30)
            .padding(.bottom, 12)
            .onGeometryChange(for: CGFloat.self, of: \.size.height) { height = $0 }
        }
        .sheetStyle(height: height)
    }

    private var newHaulRow: some View {
        Button(action: onNew) {
            HStack(spacing: 12) {
                RoundedRectangle(cornerRadius: 14)
                    .strokeBorder(Color.line, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                    .frame(width: 48, height: 48)
                    .overlay { Image(systemName: "plus").font(.system(size: 18, weight: .medium)) }
                HaulLines(name: "New haul", detail: "Pick a place or type a name")
                Image(systemName: "chevron.right")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color.muted)
            }
            .frame(minHeight: 64)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    private var list: some View {
        let rows = (newHaul.map { [RecentHaul(haul: $0, newest: nil)] } ?? [])
            + hauls.filter { $0.id != newHaul?.id }
        return VStack(spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                if index > 0 { Color.hairline.frame(height: 1) }
                haulRow(row, isNew: row.id == newHaul?.id)
            }
        }
    }

    private func haulRow(_ row: RecentHaul, isNew: Bool) -> some View {
        let isChosen = row.id == chosen
        let detail = isNew
            ? ChosenHaul(haul: row.haul, isNew: true).summary(today: today)
            : row.haul.summary(today: today)
        return Button { onPick(row.haul) } label: {
            HStack(spacing: 12) {
                HaulThumbnail(item: row.newest, photo: photo)
                HaulLines(name: row.haul.name, detail: detail, hasPlace: row.haul.place != nil)
                if row.id == nowIn {
                    Text("Now in")
                        .font(.manrope(12, .bold))
                        .foregroundStyle(Color.muted)
                }
                Tick(isOn: isChosen)
            }
            .padding(.vertical, 8)
            .frame(minHeight: 64)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}

/// A haul's name over a line about it, such as when it was and how many items it has. A
/// haul at a place has a small pin before that line. An empty line is left out.
struct HaulLines: View {
    let name: String
    let detail: String
    var hasPlace = false

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(name).font(.label).lineLimit(1)
            if !detail.isEmpty || hasPlace {
                HStack(spacing: 4) {
                    if hasPlace {
                        Image(systemName: "mappin")
                            .font(.system(size: 11, weight: .bold))
                            .accessibilityLabel("Has a place")
                    }
                    Text(detail).lineLimit(1)
                }
                .font(.manrope(13, .medium))
                .foregroundStyle(Color.muted)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The main photo of a haul's newest item, or a blank square until it loads.
private struct HaulThumbnail: View {
    let item: Item?
    let photo: (Item) async -> UIImage?

    @State private var image: UIImage?

    var body: some View {
        PhotoOrBlank(image: image)
            .frame(width: 48, height: 48)
            .clipShape(.rect(cornerRadius: 14))
            .shadow(color: .black.opacity(0.08), radius: 3, y: 2)
            .task(id: item?.mainPhoto) {
                image = nil
                if let item { image = await photo(item) }
            }
            .accessibilityHidden(true)
    }
}

/// A round tick: filled when it's the one chosen, an empty ring when not.
private struct Tick: View {
    let isOn: Bool

    var body: some View {
        Circle()
            .fill(isOn ? Color.ink : .clear)
            .overlay { if !isOn { Circle().strokeBorder(Color.line, lineWidth: 1.5) } }
            .overlay {
                if isOn {
                    Image(systemName: "checkmark")
                        .font(.system(size: 12, weight: .heavy))
                        .foregroundStyle(.white)
                }
            }
            .frame(width: 26, height: 26)
            .accessibilityHidden(true)
    }
}

/// A white card with an icon in a grey circle, as the haul row and the haul date are.
struct PickCard<Content: View>: View {
    let systemImage: String
    var isDashed = false
    @ViewBuilder let content: Content

    var body: some View {
        HStack(spacing: 12) {
            Circle()
                .fill(Color.well)
                .frame(width: 34, height: 34)
                .overlay { Image(systemName: systemImage).font(.system(size: 15, weight: .semibold)) }
            content
            Image(systemName: "chevron.right")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Color.muted)
        }
        .padding(.leading, 10)
        .padding(.trailing, 14)
        .padding(.vertical, 10)
        .frame(minHeight: 58)
        .background(.white, in: .rect(cornerRadius: 20))
        .overlay {
            if isDashed {
                RoundedRectangle(cornerRadius: 20)
                    .strokeBorder(Color.line, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
            } else {
                RoundedRectangle(cornerRadius: 20).strokeBorder(.black.opacity(0.05))
            }
        }
        .contentShape(.rect)
    }
}
