import SwiftUI

/// The app once signed in: its tabs, and the bar that switches between them.
struct MainView: View {
    let account: Account

    @State private var collection: ItemCollection
    @State private var tab = Tab.collection
    @State private var jumpToTopCount = 0
    @State private var pages: [Page] = []
    @State private var isLogging = false
    /// How many items have been deleted with My collection to go back to, so "Item
    /// deleted" shows there after each.
    @State private var deletedCount = 0
    /// The same for a haul's page to go back to.
    @State private var haulPageDeletedCount = 0

    init(account: Account, collection: ItemCollection) {
        self.account = account
        _collection = State(initialValue: collection)
    }

    var body: some View {
        NavigationStack(path: $pages) {
            // Both stay loaded, so each tab keeps its place.
            ZStack {
                CollectionView(
                    collection: collection, jumpToTopCount: jumpToTopCount,
                    onLogItem: { isLogging = true }, onOpen: { pages = [.item($0)] },
                    onOpenHaul: { pages = [.haul($0.id)] }
                )
                .modifier(Shown(tab == .collection))
                ProfileView(account: account)
                    .modifier(Shown(tab == .profile))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Color.paper)
            .foregroundStyle(Color.ink)
            .safeAreaInset(edge: .bottom) {
                TabBar(selection: tab, onSelect: select) { isLogging = true }
                    .overlay(alignment: .top) {
                        if deletedCount > 0 {
                            DeletedToast()
                                .offset(y: -66)
                                // Starts the four seconds again for another delete.
                                .id(deletedCount)
                        }
                    }
            }
            .toolbar(.hidden)
            .navigationDestination(for: Page.self) { page in
                switch page {
                case .item(let item):
                    ItemPage(collection: collection, opened: item, onDeleted: showDeleted)
                case .haul(let haul):
                    HaulPage(
                        collection: collection, haulID: haul, deletedCount: haulPageDeletedCount,
                        onOpen: { pages.append(.item($0)) },
                        // Back to My collection, on the Hauls view it was opened from.
                        onGone: { pages = [] })
                }
            }
        }
        .fullScreenCover(isPresented: $isLogging) {
            NewItemPicker(
                collection: collection, onClose: { isLogging = false }, onSaved: showNewItems)
        }
    }

    /// Back to where the deleted item was opened from, with its tile gone.
    private func showDeleted() {
        let next = pages.afterDeleting { collection.haul($0) != nil }
        pages = next.pages
        switch next.toast {
        case .collection: deletedCount += 1
        case .haulPage: haulPageDeletedCount += 1
        }
    }

    private func select(_ tapped: Tab) {
        if tapped == .collection, tab == .collection { jumpToTopCount += 1 }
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
    case profile = "Profile"

    var icon: String {
        switch self {
        case .collection: "square.grid.2x2"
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
