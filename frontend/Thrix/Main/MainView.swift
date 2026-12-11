import SwiftUI

/// The app once signed in: its tabs, and the bar that switches between them.
struct MainView: View {
    let account: Account

    @State private var collection: ItemCollection
    @State private var tab = Tab.collection
    @State private var jumpToTopCount = 0
    @State private var openItems: [Item] = []
    @State private var isLogging = false

    init(account: Account, collection: ItemCollection = .live) {
        self.account = account
        _collection = State(initialValue: collection)
    }

    var body: some View {
        NavigationStack(path: $openItems) {
            // Both stay loaded, so each tab keeps its place.
            ZStack {
                CollectionView(
                    collection: collection, jumpToTopCount: jumpToTopCount,
                    onLogItem: { isLogging = true }, onOpen: { openItems = [$0] }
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
            }
            .toolbar(.hidden)
            .navigationDestination(for: Item.self) { _ in
                ComingSoonPage(title: "Item")
            }
        }
        .fullScreenCover(isPresented: $isLogging) {
            VStack(alignment: .leading, spacing: 0) {
                Button { isLogging = false } label: { Image(systemName: "xmark") }
                    .buttonStyle(IconButtonStyle())
                    .accessibilityLabel("Close")
                    .padding(.horizontal, 16)
                ComingSoonPage(title: "New item")
            }
            .background(Color.paper)
        }
    }

    private func select(_ tapped: Tab) {
        if tapped == .collection, tab == .collection { jumpToTopCount += 1 }
        tab = tapped
    }
}

/// Hides a tab without unloading it.
private struct Shown: ViewModifier {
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
