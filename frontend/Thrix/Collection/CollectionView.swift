import SwiftUI

/// Which of the collection's two views is shown.
enum CollectionShown {
    case items, hauls
}

struct CollectionView: View {
    let collection: ItemCollection
    /// Goes up each time the view shown should jump to the top.
    let jumpToTopCount: Int
    let onLogItem: () -> Void
    let onOpen: (Item) -> Void
    /// Opens a haul from the Hauls view.
    let onOpenHaul: (Haul) -> Void

    /// Items each time the app opens, then whatever was picked while it's open.
    @State private var shown = CollectionShown.items

    var body: some View {
        Group {
            switch collection.state {
            case .loading: LoadingCollection()
            case .loaded([]): EmptyCollection(onLogItem: onLogItem)
            case .loaded(let items):
                FullCollection(
                    collection: collection, items: items, shown: $shown,
                    jumpToTopCount: jumpToTopCount, onOpen: onOpen, onOpenHaul: onOpenHaul)
            case .failed: FailedCollection { Task { await collection.load() } }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .task { await collection.load() }
    }
}

private struct CollectionTitle: View {
    let subtitle: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            DisplayHeading("My collection")
            if let subtitle {
                Text(subtitle)
                    .font(.small)
                    .foregroundStyle(Color.muted)
            }
        }
        .padding(.top, 4)
    }
}

/// Both views stay loaded, so each keeps its place.
private struct FullCollection: View {
    let collection: ItemCollection
    let items: [Item]
    @Binding var shown: CollectionShown
    let jumpToTopCount: Int
    let onOpen: (Item) -> Void
    let onOpenHaul: (Haul) -> Void

    @AppStorage(ZoomLevel.savedKey) private var level = ZoomLevel.three
    @State private var position = PhotoGridPosition()
    @State private var headerHeight: CGFloat = 0
    @State private var monthHeight: CGFloat = 0
    /// Go up each time that view should jump to the top: only the one shown does.
    @State private var itemsJumpCount = 0
    @State private var haulsJumpCount = 0

    var body: some View {
        // Below the safe area: the space above the first row, and the part of it that still
        // covers the rows after scrolling.
        let top = headerHeight + monthHeight + 28
        let topCover = monthHeight + 8
        ZStack {
            GeometryReader { screen in
                let safe = screen.safeAreaInsets
                ZStack(alignment: .topLeading) {
                    PhotoGrid(
                        items: items, photo: collection.photo, level: $level, position: position,
                        top: safe.top + top,
                        bottom: safe.bottom + 14,
                        topCover: safe.top + topCover,
                        jumpToTopCount: itemsJumpCount, onTap: onOpen
                    )
                    .ignoresSafeArea()

                    chrome(
                        scrolled: position.scrolled,
                        month: position.topItem.map { HaulMonth(containing: $0.day).title })
                }
            }
            .modifier(Shown(shown == .items))

            HaulList(
                hauls: collection.recentHauls, today: collection.today, photo: collection.photo,
                jumpToTopCount: haulsJumpCount, onOpen: onOpenHaul,
                chrome: chrome, top: top, topCover: topCover)
                .modifier(Shown(shown == .hauls))
        }
        .onChange(of: jumpToTopCount) {
            switch shown {
            case .items: itemsJumpCount += 1
            case .hauls: haulsJumpCount += 1
            }
        }
    }

    /// What floats over a view: the title, counts and switch, which scroll away with it, the
    /// month of the top of it, which stops at the top, and the fades.
    private func chrome(scrolled: CGFloat, month: String?) -> some View {
        GeometryReader { screen in
            ZStack(alignment: .topLeading) {
                fades(screen.safeAreaInsets, scrolled: scrolled)

                VStack(alignment: .leading, spacing: 14) {
                    CollectionTitle(subtitle: collection.counts).allowsHitTesting(false)
                    CollectionSwitch(shown: $shown)
                }
                .onGeometryChange(for: CGFloat.self, of: \.size.height) { headerHeight = $0 }
                .padding(.horizontal, 20)
                .offset(y: -scrolled)
                .accessibilitySortPriority(2)

                if let month { self.month(month, scrolled: scrolled) }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilitySortPriority(1)
    }

    private func month(_ title: String, scrolled: CGFloat) -> some View {
        Text(title)
            .font(.manrope(13, .semibold))
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background(.white.opacity(0.92), in: .capsule)
            .overlay(Capsule().strokeBorder(.black.opacity(0.06)))
            .shadow(color: .black.opacity(0.06), radius: 5, y: 2)
            .onGeometryChange(for: CGFloat.self, of: \.size.height) { monthHeight = $0 }
            .padding(.horizontal, 20)
            // Scrolls with the title, then stops at the top.
            .offset(y: max(4, headerHeight + 14 - scrolled))
            .allowsHitTesting(false)
            .accessibilitySortPriority(1)
    }

    /// Keep the clock and the nav bar readable over the photos.
    private func fades(_ safe: EdgeInsets, scrolled: CGFloat) -> some View {
        VStack(spacing: 0) {
            LinearGradient(colors: [.paper, .paper.opacity(0)], startPoint: .top, endPoint: .bottom)
                .frame(height: safe.top + 24)
                .opacity(min(1, max(0, scrolled / 40)))
            Spacer(minLength: 0)
            LinearGradient(colors: [.paper.opacity(0), .paper], startPoint: .top, endPoint: .bottom)
                .frame(height: safe.bottom + 24)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Switches between the Items and Hauls views. VoiceOver reads it as two buttons.
private struct CollectionSwitch: View {
    @Binding var shown: CollectionShown

    var body: some View {
        HStack(spacing: 0) {
            option(.items, "Items")
            option(.hauls, "Hauls")
        }
        .padding(4)
        .background(.white, in: .capsule)
        .overlay(Capsule().strokeBorder(.black.opacity(0.06)))
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    private func option(_ value: CollectionShown, _ title: String) -> some View {
        let isOn = shown == value
        return Button { shown = value } label: {
            Text(title)
                .font(.manrope(15, .semibold))
                .foregroundStyle(isOn ? .white : Color.ink)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(isOn ? Color.ink : .clear, in: .capsule)
                .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

private struct LoadingCollection: View {
    private let columns = ZoomLevel.three.columns
    private let style = ZoomLevel.three.style

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            CollectionTitle(subtitle: "Loading…")
            LazyVGrid(
                columns: Array(repeating: GridItem(spacing: style.gap), count: columns),
                spacing: style.gap
            ) {
                ForEach(0..<15, id: \.self) { _ in
                    RoundedRectangle(cornerRadius: style.cornerRadius - style.frameWidth)
                        .fill(Color.blank)
                        .padding(style.frameWidth)
                        .background(.white, in: .rect(cornerRadius: style.cornerRadius))
                        .aspectRatio(PhotoGridGeometry.photoShape, contentMode: .fit)
                }
            }
            .accessibilityHidden(true)
        }
        .padding(.horizontal, PhotoGridGeometry.margin)
        // Rows that don't fit run off the bottom of the screen.
        .frame(minHeight: 0, maxHeight: .infinity, alignment: .top)
    }
}

private struct EmptyCollection: View {
    let onLogItem: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                CollectionTitle(subtitle: "No items yet")
                HStack(spacing: 14) {
                    Button(action: onLogItem) {
                        VStack(spacing: 10) {
                            Image(systemName: "hanger").font(.system(size: 36))
                            Text("Log your first item").font(.label)
                        }
                        .padding(.horizontal, 12)
                        .frame(maxWidth: .infinity, minHeight: 210, maxHeight: .infinity)
                        .modifier(DashedTile(line: .line, fill: 0.55))
                    }
                    .buttonStyle(.plain)
                    Color.clear
                        .modifier(DashedTile(line: .outline, fill: 0.35))
                        .accessibilityHidden(true)
                }
                .fixedSize(horizontal: false, vertical: true)
                VStack(alignment: .leading, spacing: 6) {
                    Text("Your finds will live here").font(.cardTitle)
                    Text("Snap a photo of something you found. Prettify can tidy it up for you.")
                        .font(.body15)
                        .foregroundStyle(Color.muted)
                }
                .padding(.horizontal, 6)
                .padding(.top, 12)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 14)
        }
        .scrollBounceBehavior(.basedOnSize)
    }
}

private struct DashedTile: ViewModifier {
    let line: Color
    let fill: Double

    func body(content: Content) -> some View {
        content
            .background(.white.opacity(fill), in: .rect(cornerRadius: 28))
            .overlay {
                RoundedRectangle(cornerRadius: 28)
                    .strokeBorder(line, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
            }
            .contentShape(.rect(cornerRadius: 28))
    }
}

private struct FailedCollection: View {
    let onTryAgain: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            CollectionTitle(subtitle: nil)
            VStack(spacing: 20) {
                VStack(spacing: 6) {
                    Text("Couldn't load your collection").font(.cardTitle)
                    Text("Check your connection and try again.")
                        .font(.body15)
                        .foregroundStyle(Color.muted)
                }
                .multilineTextAlignment(.center)
                Button("Try again", action: onTryAgain)
                    .buttonStyle(PlainPillButtonStyle())
                    .frame(maxWidth: 160)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(.horizontal, 20)
        .onAppear {
            AccessibilityNotification.Announcement("Couldn't load your collection").post()
        }
    }
}

#if DEBUG
private struct LoadingError: Error {}

#Preview("Items") { MainView(account: .preview, collection: .preview { SampleItems.all }) }
#Preview("Loading") {
    MainView(
        account: .preview,
        collection: .preview { try await Task.sleep(for: .seconds(999)); return [] })
}
#Preview("Empty") { MainView(account: .preview, collection: .preview { [] }) }
#Preview("Failed") { MainView(account: .preview, collection: .preview { throw LoadingError() }) }

extension ItemCollection {
    /// The sample items, with their small photos on the phone. Nothing can be downloaded.
    static func preview(
        fetchItems: @escaping @MainActor () async throws -> [SavedItem]
    ) -> ItemCollection {
        ItemCollection(
            copy: SampleItems.copy(),
            fullPhotos: FullPhotos(folder: .temporaryDirectory.appending(path: "FullPhotos-\(UUID())")),
            fetchItems: { CollectionOnAWS(items: try await fetchItems(), hauls: SampleItems.hauls) },
            fetchItem: { _ in throw LoadingError() },
            saveItems: { batch, _ in BatchSaved(loggedAt: .now, haul: batch.haul.haul) },
            editItem: { _, _ in throw LoadingError() }, deleteItem: { _ in throw LoadingError() },
            editHaul: { _, _ in throw LoadingError() }, deleteHaul: { _ in throw LoadingError() },
            downloadPhoto: { _ in throw LoadingError() }, downloadFullPhoto: { _ in throw LoadingError() },
            isSignedIn: { true })
    }
}

private extension Account {
    static let preview = Account(method: .email, email: "mia@example.com")
}
#endif
