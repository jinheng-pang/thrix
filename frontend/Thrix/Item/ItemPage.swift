import SwiftUI

/// One item: its photos, the haul it's in, when it was logged, and its notes. Opens straight away from the
/// phone's copy, then loads the photos full size and quietly takes on changes from AWS.
struct ItemPage: View {
    let collection: ItemCollection
    /// The item as it was when it was tapped.
    let opened: Item
    /// Opens its haul's page.
    var onOpenHaul: (UUID) -> Void = { _ in }
    /// Called with the haul it was in, once it's moved out on the edit page and the haul
    /// went with it.
    var onHaulRemoved: (UUID) -> Void = { _ in }
    /// Called once it's deleted on the edit page.
    var onDeleted: () -> Void = {}

    @Environment(\.dismiss) private var dismiss
    /// Which photo is showing, shared with the full-screen viewer.
    @State private var index = 0
    @State private var isViewing = false
    @State private var isEditing = false
    /// The haul it was in when the edit page opened.
    @State private var haulBeforeEditing: UUID?
    /// Why the edit page closed, if the item went with it.
    @State private var leftEditing: LeftEditing?

    private enum LeftEditing {
        /// Deleted on the edit page.
        case deleted
        /// Deleted on another phone, found when the edit was saved.
        case gone
    }
    /// The best copy of each photo so far, by photo ID.
    @State private var loaded: [UUID: UIImage] = [:]
    /// Photos that couldn't be downloaded.
    @State private var failed: Set<UUID> = []
    @State private var isDeleted = false
    /// Deleted while full screen, so it's said once that has closed.
    @State private var wasDeletedWhileViewing = false

    /// As the collection has it now, which changes if it was changed on another phone.
    private var item: Item { collection.item(opened.id) ?? opened }

    var body: some View {
        let photos = ItemPagePhotos(item, loaded: loaded, failed: failed)
        VStack(spacing: 14) {
            header
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    PhotoPager(photos: photos, index: $index, onTryAgain: tryAgain) { isViewing = true }
                    if let haul = collection.haul(item.haul) { haulCard(haul).padding(.top, 12) }
                    Text(LoggedLine.text(for: item.loggedAt))
                        .font(.small)
                        .foregroundStyle(Color.muted)
                        .padding(.top, 10)
                    notes.padding(.top, 18)
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 40)
            }
            .overlay(alignment: .bottom) { fade }
            .ignoresSafeArea(edges: .bottom)
        }
        .background(Color.paper)
        .foregroundStyle(Color.ink)
        .toolbar(.hidden)
        .background(EdgeSwipeBack())
        // The edit page closes before this page does, rather than both at once.
        .fullScreenCover(
            isPresented: $isEditing,
            onDismiss: {
                switch leftEditing {
                case .deleted: onDeleted()
                case .gone: dismiss()
                case nil: sayIfHaulRemoved()
                }
            }
        ) {
            EditItemPage(
                collection: collection, item: item,
                onDeleted: {
                    leftEditing = .deleted
                    isEditing = false
                },
                onGone: {
                    leftEditing = .gone
                    isEditing = false
                })
        }
        .fullScreenCover(isPresented: $isViewing) {
            // An alert raised while this is still closing wouldn't show.
            if wasDeletedWhileViewing { isDeleted = true }
        } content: {
            PhotoViewer(photos: photos, index: $index, onTryAgain: tryAgain)
        }
        .alert("This item has been deleted", isPresented: $isDeleted) {
            Button("OK") { dismiss() }
        }
        .task {
            guard await collection.refresh(opened) == .deleted else { return }
            if isViewing {
                wasDeletedWhileViewing = true
                isViewing = false
            } else {
                isDeleted = true
            }
        }
        // Again if its photos changed on another phone.
        .task(id: [item.mainPhoto] + item.extraPhotos) { await loadPhotos() }
        .onChange(of: item.extraPhotos.count) {
            index = min(index, item.extraPhotos.count)
        }
    }

    /// The main photo's small copy straight away, then every photo full size.
    private func loadPhotos() async {
        let item = item
        if loaded[item.mainPhoto] == nil, let small = await collection.photo(of: item) {
            loaded[item.mainPhoto] = small
        }
        await withTaskGroup(of: (UUID, UIImage?).self) { group in
            for photo in [item.mainPhoto] + item.extraPhotos where !failed.contains(photo) {
                group.addTask { await (photo, collection.fullPhoto(photo, of: item)) }
            }
            for await (photo, image) in group { show(image, as: photo) }
        }
    }

    private func tryAgain(_ photo: UUID) {
        failed.remove(photo)
        Task { show(await collection.fullPhoto(photo, of: item), as: photo) }
    }

    /// A photo full size once it's arrived, or that it couldn't be downloaded.
    private func show(_ fullSize: UIImage?, as photo: UUID) {
        if let fullSize { loaded[photo] = fullSize } else { failed.insert(photo) }
    }

    private var header: some View {
        HStack {
            Button { dismiss() } label: { Image(systemName: "chevron.left") }
                .buttonStyle(IconButtonStyle())
                .accessibilityLabel("Back")
            Spacer()
            Button("Edit") {
                haulBeforeEditing = item.haul
                isEditing = true
            }
                .buttonStyle(PlainPillButtonStyle(font: .label, height: 46, border: .black.opacity(0.06)))
                .fixedSize()
        }
        .padding(.horizontal, 16)
        .padding(.top, 4)
    }

    /// Says so if the item was moved out of its haul on the edit page and was the last in it.
    private func sayIfHaulRemoved() {
        guard let before = haulBeforeEditing, before != item.haul, collection.haul(before) == nil else { return }
        onHaulRemoved(before)
    }

    private func haulCard(_ haul: Haul) -> some View {
        let today = collection.today
        return Button { onOpenHaul(haul.id) } label: {
            PickCard(systemImage: haul.icon) {
                HaulLines(name: haul.name, detail: haul.cardDetail(today: today))
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(haul.spokenCard(today: today))
    }

    private var notes: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Notes")
                .font(.label)
                .accessibilityAddTraits(.isHeader)
            Group {
                if item.notes.allSatisfy(\.isWhitespace) {
                    Text("No notes yet. Tap Edit to add some.").foregroundStyle(Color.muted)
                } else {
                    // As typed: line breaks kept, and nothing read as formatting.
                    Text(verbatim: item.notes).textSelection(.enabled)
                }
            }
            .font(.body15)
            .lineSpacing(4)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// Notes fade out under the home indicator rather than running into it.
    private var fade: some View {
        LinearGradient(colors: [.paper.opacity(0), .paper], startPoint: .top, endPoint: .bottom)
            .frame(height: 60)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// The photos, framed, with dots under them. Swipe between them, or tap one to see it full screen.
private struct PhotoPager: View {
    let photos: ItemPagePhotos
    @Binding var index: Int
    let onTryAgain: (UUID) -> Void
    let onOpen: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            TabView(selection: $index) {
                ForEach(photos.all) { photo in
                    Color.blank
                        .overlay {
                            switch photo.showing {
                            case .photo(let image):
                                Image(uiImage: image)
                                    .resizable()
                                    .scaledToFill()
                            case .loading:
                                EmptyView()
                            case .failed:
                                CouldntLoad(color: .muted) { onTryAgain(photo.photoID) }
                            }
                        }
                        .clipped()
                        .contentShape(.rect)
                        .onTapGesture(perform: onOpen)
                        .tag(photo.id)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .clipShape(.rect(cornerRadius: 30))
            .padding(4)
            .background(.white, in: .rect(cornerRadius: 34))
            .shadow(color: .black.opacity(0.06), radius: 5, y: 2)
            // 350 by 400 on the design's phone.
            .aspectRatio(7 / 8, contentMode: .fit)
            .photoSwitching(photos, index: $index, onTryAgain: onTryAgain)
            .accessibilityAddTraits(.isButton)
            .accessibilityHint("Shows it full screen")
            .accessibilityAction(.default, onOpen)

            if photos.hasDots {
                PageDots(count: photos.all.count, current: index, on: .ink, off: .line)
                    .padding(.top, 14)
                    .padding(.bottom, 4)
            }
        }
    }
}

/// Says an extra photo couldn't be downloaded, with a button to try again.
struct CouldntLoad: View {
    let color: Color
    let onTryAgain: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            Text("Couldn't load this photo")
                .font(.small)
                .foregroundStyle(color)
            Button("Try again", action: onTryAgain)
                .buttonStyle(PlainPillButtonStyle(font: .label, height: 40, border: .black.opacity(0.06)))
                .fixedSize()
        }
        .padding(20)
    }
}

/// Where you are among the photos. Not buttons.
struct PageDots: View {
    let count: Int
    let current: Int
    let on: Color
    let off: Color

    var body: some View {
        HStack(spacing: 6) {
            ForEach(0..<count, id: \.self) { dot in
                Capsule()
                    .fill(dot == current ? on : off)
                    .frame(width: dot == current ? 18 : 6, height: 6)
            }
        }
        .frame(maxWidth: .infinity)
        .animation(.snappy, value: current)
        .accessibilityHidden(true)
    }
}

extension View {
    /// Makes a row of photos one VoiceOver element, named for the photo showing, where
    /// swiping up or down moves between them. One that couldn't load says so, and can be
    /// tried again.
    func photoSwitching(
        _ photos: ItemPagePhotos, index: Binding<Int>, onTryAgain: @escaping (UUID) -> Void
    ) -> some View {
        let current = photos.all[min(index.wrappedValue, photos.all.count - 1)]
        return accessibilityElement(children: .ignore)
            .accessibilityLabel(current.spokenName)
            .accessibilityValue(current.showing == .failed ? "Couldn't load this photo" : "")
            .accessibilityAddTraits(.isImage)
            .accessibilityActions {
                if current.showing == .failed {
                    Button("Try again") { onTryAgain(current.photoID) }
                }
            }
            .modifier(Adjustable(isOn: photos.hasDots, count: photos.all.count, index: index))
    }
}

/// Swiping up or down with VoiceOver moves between the photos, when there's more than one.
private struct Adjustable: ViewModifier {
    let isOn: Bool
    let count: Int
    @Binding var index: Int

    func body(content: Content) -> some View {
        if isOn {
            content.accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: index = min(index + 1, count - 1)
                case .decrement: index = max(index - 1, 0)
                @unknown default: break
                }
            }
        } else {
            content
        }
    }
}

#if DEBUG
#Preview("Six photos") {
    let collection = ItemCollection.preview { SampleItems.all }
    NavigationStack { ItemPage(collection: collection, opened: Item(SampleItems.all[0])) }
        .task { await collection.load() }
}
#Preview("One photo") {
    let collection = ItemCollection.preview { SampleItems.all }
    NavigationStack { ItemPage(collection: collection, opened: Item(SampleItems.all[3])) }
        .task { await collection.load() }
}
#endif
