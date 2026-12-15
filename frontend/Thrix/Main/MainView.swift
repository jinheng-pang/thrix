import SwiftUI

/// The app once signed in: its tabs, and the bar that switches between them.
struct MainView: View {
    let account: Account

    @State private var collection: ItemCollection
    @State private var tab = Tab.collection
    @State private var jumpToTopCount = 0
    @State private var pages: [Page] = []
    @State private var isLogging = false
    /// How many items and hauls have been deleted with a tab to go back to, so "Item
    /// deleted" or "Haul deleted" shows there after each.
    @State private var deletedCount = 0
    /// Which of them the last one was.
    @State private var lastDeleted = Deletion.Thing.item
    /// The same count for items with a haul's page to go back to.
    @State private var haulPageDeletedCount = 0
    @State private var thriftMap: ThriftMap
    /// How much of the screen the Map tab's pin sheet covers, and the most it can.
    @State private var sheetHeight: CGFloat = 0
    @State private var screenHeight: CGFloat = 0
    @State private var tabBarHeight: CGFloat = 0
    /// The home indicator's height, under the sheet.
    @State private var bottomInset: CGFloat = 0

    init(account: Account, collection: ItemCollection) {
        self.account = account
        _collection = State(initialValue: collection)
        _thriftMap = State(initialValue: ThriftMap(collection: collection))
    }

    var body: some View {
        NavigationStack(path: $pages) {
            // All stay loaded, so each tab keeps its place.
            ZStack {
                CollectionView(
                    collection: collection, jumpToTopCount: jumpToTopCount,
                    onLogItem: { isLogging = true }, onOpen: { pages = [.item($0)] },
                    onOpenHaul: { pages = [.haul($0.id)] }
                )
                .modifier(Shown(tab == .collection))
                MapTab(
                    map: thriftMap, isShown: tab == .map,
                    sheetHeight: openSheet == nil ? 0 : sheetHeight + bottomInset)
                    .modifier(Shown(tab == .map))
                ProfileView(account: account)
                    .modifier(Shown(tab == .profile))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Color.paper)
            .foregroundStyle(Color.ink)
            .safeAreaInset(edge: .bottom) {
                TabBar(selection: tab, onSelect: select) { isLogging = true }
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { tabBarHeight = $0 }
            }
            // Over the nav bar.
            .overlay(alignment: .bottom) { sheet }
            // Above the nav bar, or the Map tab's sheet if it's open.
            .overlay(alignment: .bottom) {
                if deletedCount > 0 {
                    DeletedToast(thing: lastDeleted)
                        .padding(.bottom, openSheet == nil ? tabBarHeight + 22 : sheetHeight + 16)
                        // Starts the four seconds again for another delete.
                        .id(deletedCount)
                }
            }
            .animation(.snappy(duration: 0.3), value: openSheet?.id)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { screenHeight = $0 }
            .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.bottom } action: { bottomInset = $0 }
            // Its place lost its last haul. Closed, so it doesn't open again if the place
            // comes back.
            .onChange(of: thriftMap.openPin == nil) { _, isGone in if isGone { thriftMap.close() } }
            .toolbar(.hidden)
            .navigationDestination(for: Page.self) { page in
                switch page {
                case .item(let item):
                    ItemPage(
                        collection: collection, opened: item,
                        onOpenHaul: { pages = pages.openingHaul($0) },
                        onHaulRemoved: takeOut,
                        onDeleted: showDeleted)
                case .haul(let haul):
                    HaulPage(
                        collection: collection, haulID: haul, deletedCount: haulPageDeletedCount,
                        onOpen: { pages.append(.item($0)) },
                        onDeleted: {
                            pages = []
                            say(.haul)
                        },
                        // Back to the tab it was opened from: My collection on the Hauls
                        // view, or the Map.
                        onGone: { pages = [] })
                }
            }
        }
        .fullScreenCover(isPresented: $isLogging) {
            NewItemPicker(
                collection: collection, onClose: { isLogging = false }, onSaved: showNewItems)
        }
        .task { await thriftMap.watch(.live) }
    }

    /// The Map tab's open pin, while the Map is showing.
    private var openSheet: MapPin? {
        tab == .map ? thriftMap.openPin : nil
    }

    @ViewBuilder private var sheet: some View {
        if let pin = openSheet {
            PlaceSheet(
                pin: pin, today: collection.today, maxHeight: screenHeight / 2, photo: collection.photo(of:),
                onOpen: { pages = [.haul($0.id)] }, onClose: thriftMap.close
            )
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { sheetHeight = $0 }
            .transition(.move(edge: .bottom))
        }
    }

    /// Back to where the deleted item was opened from, with its tile gone.
    private func showDeleted() {
        let next = pages.afterDeleting { collection.haul($0) != nil }
        pages = next.pages
        switch next.toast {
        case .collection: say(.item)
        case .haulPage: haulPageDeletedCount += 1
        }
    }

    /// Takes the page of a haul that's gone out from under the item's page, with nothing to
    /// see: unless it's told not to, the stack animates as if going back.
    private func takeOut(haul: UUID) {
        let left = pages.removing(haul: haul)
        guard left != pages else { return }
        var quietly = Transaction()
        quietly.disablesAnimations = true
        withTransaction(quietly) { pages = left }
    }

    /// Shows that one was deleted, over the tabs.
    private func say(_ deleted: Deletion.Thing) {
        lastDeleted = deleted
        deletedCount += 1
    }

    private func select(_ tapped: Tab) {
        if tapped == .collection, tab == .collection { jumpToTopCount += 1 }
        if tapped == .map {
            if tab == .map {
                thriftMap.tabTappedAgain()
            } else {
                // Quietly takes on changes, as the haul page does. Offline, the copy stays.
                Task { await collection.load() }
            }
        }
        tab = tapped
    }

    private func showNewItems() {
        tab = .collection
        jumpToTopCount += 1
        isLogging = false
    }
}

private enum Tab: String {
    case collection = "Collection"
    case map = "Map"
    case profile = "Profile"

    var icon: String {
        switch self {
        case .collection: "square.grid.2x2"
        case .map: "map"
        case .profile: "person"
        }
    }
}

private struct TabBar: View {
    let selection: Tab
    let onSelect: (Tab) -> Void
    let onLogItem: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            tabButton(.collection)
            tabButton(.map)
            Button(action: onLogItem) {
                Image(systemName: "plus")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 56, height: 56)
                    .background(Color.ink, in: .circle)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Log an item")
            tabButton(.profile)
        }
        .padding(.horizontal, 10)
        .frame(minHeight: 72)
        .background {
            Capsule().fill(.white).shadow(color: .black.opacity(0.1), radius: 15, y: 12)
        }
        .overlay(Capsule().strokeBorder(.black.opacity(0.06)))
        .padding(.horizontal, 20)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    private func tabButton(_ tab: Tab) -> some View {
        let isOn = tab == selection
        return Button { onSelect(tab) } label: {
            VStack(spacing: 4) {
                Image(systemName: tab.icon).font(.system(size: 20, weight: .medium))
                Text(tab.rawValue).font(.manrope(11, isOn ? .bold : .semibold))
            }
            .frame(maxWidth: .infinity, minHeight: 56)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .foregroundStyle(isOn ? Color.ink : .muted)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}
