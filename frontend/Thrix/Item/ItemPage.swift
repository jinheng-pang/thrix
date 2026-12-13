import SwiftUI

/// One item: its photos, when it was logged, and its notes.
struct ItemPage: View {
    let item: Item

    @Environment(\.dismiss) private var dismiss
    /// Which photo is showing, shared with the full-screen viewer.
    @State private var index = 0
    @State private var isViewing = false
    @State private var isEditing = false

    var body: some View {
        let photos = ItemPagePhotos(item)
        VStack(spacing: 14) {
            header
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    PhotoPager(photos: photos, index: $index) { isViewing = true }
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
        .navigationDestination(isPresented: $isEditing) { ComingSoonPage(title: "Edit item") }
        .fullScreenCover(isPresented: $isViewing) { PhotoViewer(photos: photos, index: $index) }
    }

    private var header: some View {
        HStack {
            Button { dismiss() } label: { Image(systemName: "chevron.left") }
                .buttonStyle(IconButtonStyle())
                .accessibilityLabel("Back")
            Spacer()
            Button("Edit") { isEditing = true }
                .buttonStyle(PlainPillButtonStyle(font: .label, height: 46, border: .black.opacity(0.06)))
                .fixedSize()
        }
        .padding(.horizontal, 16)
        .padding(.top, 4)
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
    let onOpen: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            TabView(selection: $index) {
                ForEach(photos.all) { photo in
                    Color.blank
                        .overlay {
                            Image(uiImage: photo.image)
                                .resizable()
                                .scaledToFill()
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
            .photoSwitching(photos, index: $index)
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
    /// swiping up or down moves between them.
    @ViewBuilder
    func photoSwitching(_ photos: ItemPagePhotos, index: Binding<Int>) -> some View {
        let named = accessibilityElement(children: .ignore)
            .accessibilityLabel(photos.all[min(index.wrappedValue, photos.all.count - 1)].spokenName)
            .accessibilityAddTraits(.isImage)
        if photos.hasDots {
            named.accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: index.wrappedValue = min(index.wrappedValue + 1, photos.all.count - 1)
                case .decrement: index.wrappedValue = max(index.wrappedValue - 1, 0)
                @unknown default: break
                }
            }
        } else {
            named
        }
    }
}

#if DEBUG
#Preview("Six photos") {
    NavigationStack { ItemPage(item: SampleItems.all[0]) }
}
#Preview("One photo, no notes") {
    let sample = SampleItems.all[1]
    NavigationStack {
        ItemPage(item: Item(id: sample.id, mainPhoto: sample.mainPhoto, loggedAt: .now))
    }
}
#endif
