import SwiftUI

/// The app once signed in: its tabs, and the bar that switches between them.
struct MainView: View {
    let account: Account

    @State private var tab = Tab.collection

    var body: some View {
        Group {
            switch tab {
            case .collection: CollectionView()
            case .profile: ProfileView(account: account)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color.paper)
        .foregroundStyle(Color.ink)
        .safeAreaInset(edge: .bottom) { TabBar(selection: $tab) }
    }
}

private enum Tab: String, CaseIterable {
    case collection = "Collection"
    case profile = "Profile"

    var icon: String {
        switch self {
        case .collection: "house"
        case .profile: "person"
        }
    }
}

private struct TabBar: View {
    @Binding var selection: Tab

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Tab.allCases, id: \.self) { tab in
                let isOn = tab == selection
                Button {
                    selection = tab
                } label: {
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
        .padding(.horizontal, 10)
        .frame(minHeight: 72)
        .background(.white, in: .capsule)
        .overlay(Capsule().strokeBorder(.black.opacity(0.06)))
        .shadow(color: .black.opacity(0.1), radius: 15, y: 12)
        .padding(.horizontal, 20)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }
}
