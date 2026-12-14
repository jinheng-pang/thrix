import SwiftUI

/// One haul: its name, where and when it was, and its items, with Add buys to log more
/// into it. Shows the haul as the collection has it now, from the phone's copy, so it
/// opens offline too.
struct HaulPage: View {
    let collection: ItemCollection
    let haulID: UUID
    /// Goes up each time an item is deleted and this page stays.
    let deletedCount: Int
    let onOpen: (Item) -> Void
    /// Called once it's been said that the haul was deleted some other way.
    let onGone: () -> Void

    @Environment(\.dismiss) private var dismiss
    /// The haul and its items as last seen, for while the page leaves once it's gone.
    @State private var kept: (haul: Haul, items: [Item])?
    /// Deletes before the page opened, which aren't said here.
    @State private var deletedBefore: Int
    @State private var isAddingBuys = false
    @State private var isShowing = false
    @State private var isGone = false
    @State private var isNameUnderBar = false
    @State private var jumpToTopCount = 0

    private static var space: String { "HaulPage" }
    private static var start: String { "start" }

    init(
        collection: ItemCollection, haulID: UUID, deletedCount: Int,
        onOpen: @escaping (Item) -> Void, onGone: @escaping () -> Void
    ) {
        self.collection = collection
        self.haulID = haulID
        self.deletedCount = deletedCount
        self.onOpen = onOpen
        self.onGone = onGone
        _kept = State(initialValue: collection.haul(haulID).map { ($0, collection.items(in: haulID)) })
        _deletedBefore = State(initialValue: deletedCount)
    }

    private var haul: Haul? { collection.haul(haulID) ?? kept?.haul }
    private var items: [Item] {
        collection.haul(haulID) == nil ? kept?.items ?? [] : collection.items(in: haulID)
    }

    var body: some View {
        let header = haul.map { HaulHeader(haul: $0, today: collection.today) }
        VStack(spacing: 14) {
            topBar(name: header?.name)
            ScrollViewReader { scroller in
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        if let header { headerView(header).id(Self.start) }
                        grid
                    }
                    .padding(.horizontal, 20)
                    // The last row can scroll clear of Add buys.
                    .padding(.bottom, 120)
                }
                .coordinateSpace(.named(Self.space))
                .onChange(of: jumpToTopCount) {
                    scroller.scrollTo(Self.start, anchor: .top)
                }
            }
            .ignoresSafeArea(edges: .bottom)
        }
        .overlay(alignment: .bottom) { bottom }
        .background(Color.paper)
        .foregroundStyle(Color.ink)
        .toolbar(.hidden)
        .background(EdgeSwipeBack())
        .fullScreenCover(isPresented: $isAddingBuys, onDismiss: sayIfGone) {
            NewItemPicker(
                collection: collection, startingOn: haul,
                onClose: { isAddingBuys = false },
                onSaved: {
                    // Back here, at the top, where the new items are.
                    jumpToTopCount += 1
                    isAddingBuys = false
                })
        }
        .alert("This haul was deleted", isPresented: $isGone) {
            Button("OK", action: onGone)
        }
        .onAppear {
            isShowing = true
            sayIfGone()
        }
        .onDisappear { isShowing = false }
        .onChange(of: collection.haul(haulID)) { _, now in
            if let now { kept = (now, collection.items(in: haulID)) } else { sayIfGone() }
        }
        .onChange(of: collection.items(in: haulID)) { _, now in
            if let haul = collection.haul(haulID) { kept = (haul, now) }
        }
        // Quietly takes on changes, as the collection does. Offline, the copy stays.
        .task { await collection.load() }
    }

    /// Says the haul was deleted, if it's gone while this page is the one showing. Gone
    /// with an item deleted here, the page has already left.
    private func sayIfGone() {
        guard collection.isLoaded, collection.haul(haulID) == nil, isShowing, !isAddingBuys else { return }
        isGone = true
    }

    private func topBar(name: String?) -> some View {
        HStack(spacing: 10) {
            Button { dismiss() } label: { Image(systemName: "chevron.left") }
                .buttonStyle(IconButtonStyle())
                .accessibilityLabel("Back")
            Text(name ?? "")
                .font(.manrope(17, .bold))
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity)
                .opacity(isNameUnderBar ? 1 : 0)
                .accessibilityHidden(true)
            // Editing a haul comes with #15.
            Button("Edit haul") {}
                .buttonStyle(PlainPillButtonStyle(font: .label, height: 46, border: .black.opacity(0.06)))
                .fixedSize()
        }
        .padding(.horizontal, 16)
        .padding(.top, 4)
        .animation(.easeOut(duration: 0.15), value: isNameUnderBar)
    }

    private func headerView(_ header: HaulHeader) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            DisplayHeading(header.name)
                .fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: Bool.self) {
                    $0.frame(in: .named(Self.space)).maxY <= 0
                } action: { isNameUnderBar = $0 }
                .padding(.bottom, 10)
            if let area = header.area {
                meta(area, systemImage: "mappin")
                    .padding(.bottom, 6)
            }
            meta(header.detail, systemImage: "calendar")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func meta(_ text: String, systemImage: String) -> some View {
        Label {
            Text(text)
        } icon: {
            Image(systemName: systemImage).font(.system(size: 14, weight: .medium))
        }
        .labelStyle(MetaLabelStyle())
        .font(.manrope(14, .medium))
        .foregroundStyle(Color.muted)
    }

    private var grid: some View {
        let style = ZoomLevel.three.style
        return LazyVGrid(
            columns: Array(repeating: GridItem(spacing: style.gap), count: ZoomLevel.three.columns),
            spacing: style.gap
        ) {
            ForEach(items) { item in
                HaulTile(item: item, photo: collection.photo(of:), style: style) { onOpen(item) }
            }
        }
    }

    private var bottom: some View {
        ZStack(alignment: .bottom) {
            LinearGradient(
                stops: [.init(color: .paper.opacity(0), location: 0), .init(color: .paper, location: 0.55)],
                startPoint: .top, endPoint: .bottom
            )
            .frame(height: 150)
            .allowsHitTesting(false)
            .accessibilityHidden(true)

            Button { isAddingBuys = true } label: {
                Label("Add buys", systemImage: "plus")
                    .font(.button)
                    .foregroundStyle(.white)
                    .padding(.leading, 20)
                    .padding(.trailing, 26)
                    .frame(minHeight: 56)
                    .background(Color.ink, in: .capsule)
                    .shadow(color: .black.opacity(0.18), radius: 15, y: 12)
            }
            .buttonStyle(.plain)
            .padding(.bottom, 30)
            .overlay(alignment: .top) {
                if deletedCount > deletedBefore {
                    DeletedToast()
                        .fixedSize()
                        .offset(y: -62)
                        // Starts the four seconds again for another delete.
                        .id(deletedCount)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .ignoresSafeArea(edges: .bottom)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }
}

/// An icon and text on one line, the icon kept to its own width.
private struct MetaLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            configuration.icon.accessibilityHidden(true)
            configuration.title
        }
    }
}

/// One item's main photo, framed like the collection's tiles, blank until it's on the
/// phone.
private struct HaulTile: View {
    let item: Item
    let photo: (Item) async -> UIImage?
    let style: TileStyle
    let onOpen: () -> Void

    var body: some View {
        Button(action: onOpen) {
            Color.clear
                .aspectRatio(PhotoGridGeometry.photoShape, contentMode: .fit)
                .overlay { ItemPhoto(item: item, photo: photo) }
                .clipShape(.rect(cornerRadius: style.cornerRadius - style.frameWidth))
                .padding(style.frameWidth)
                .background(.white, in: .rect(cornerRadius: style.cornerRadius))
                .overlay(alignment: .topTrailing) {
                    if item.isPrettifying {
                        PrettifyBadge(size: style.badgeSize).padding(style.badgeInset)
                    }
                }
                .shadow(color: .black.opacity(0.06), radius: 5, y: 2)
                .contentShape(.rect(cornerRadius: style.cornerRadius))
        }
        .buttonStyle(TileButtonStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.loggedLabel)
        .accessibilityAddTraits([.isButton, .isImage])
    }
}

/// Dims a tile while it's pressed, as the collection's do.
private struct TileButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.7 : 1)
    }
}

#if DEBUG
#Preview {
    let collection = ItemCollection.preview { SampleItems.all }
    NavigationStack {
        HaulPage(
            collection: collection, haulID: SampleItems.hauls[0].id, deletedCount: 0,
            onOpen: { _ in }, onGone: {})
    }
    .task { await collection.load() }
}
#endif
