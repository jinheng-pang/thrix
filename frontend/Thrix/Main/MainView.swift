import SwiftUI

/// The app once signed in: its tabs, and the bar that switches between them.
struct MainView: View {
    let account: Account

    @State private var collection: ItemCollection
    @State private var tab = Tab.collection
    @State private var jumpToTopCount = 0
    @State private var openItems: [Item] = []
    @State private var isLogging = false
    /// How many items have been deleted, so "Item deleted" shows after each.
    @State private var deletedCount = 0

    init(account: Account, collection: ItemCollection) {
        self.account = account
        _collection = State(initialValue: collection)
    }

    var body: some View {
        NavigationStack(path: $openItems) {
            // Both stay loaded, so each tab keeps its place.
            ZStack {
                CollectionView(
                    collection: collection, jumpToTopCount: jumpToTopCount,
                    onLogItem: { isLogging = true }, onOpen: { openItems = [$0] },
                    // Opens the haul page, once that's built (#12).
                    onOpenHaul: { _ in }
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
            .navigationDestination(for: Item.self) { item in
                ItemPage(collection: collection, opened: item) {
                    // Back to the collection where it was, with the tile gone.
                    openItems = []
                    deletedCount += 1
                }
            }
        }
        .fullScreenCover(isPresented: $isLogging) {
            NewItemPicker(
                collection: collection, onClose: { isLogging = false }, onSaved: showNewItems)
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

/// Says an item was deleted, for four seconds, and VoiceOver reads it out.
private struct DeletedToast: View {
    @State private var isShown = true

    var body: some View {
        if isShown {
            Label("Item deleted", systemImage: "checkmark")
                .font(.manrope(14, .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
                .background(Color.ink, in: .capsule)
                .shadow(color: .black.opacity(0.2), radius: 12, y: 10)
                .transition(.opacity)
                .task {
                    // VoiceOver drops what's said while the screen is still changing.
                    try? await Task.sleep(for: .milliseconds(600))
                    AccessibilityNotification.Announcement("Item deleted").post()
                    try? await Task.sleep(for: .seconds(3.4))
                    withAnimation { isShown = false }
                }
        }
    }
}

/// Hides a view without unloading it.
struct Shown: ViewModifier {
    let isShown: Bool

    init(_ isShown: Bool) { self.isShown = isShown }

    func body(content: Content) -> some View {
        content
            .opacity(isShown ? 1 : 0)
            .allowsHitTesting(isShown)
            .accessibilityHidden(!isShown)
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
