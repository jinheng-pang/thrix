import SwiftUI

/// The chosen photos, in order.
struct BatchRow: View {
    let batch: Batch

    var body: some View {
        ScrollViewReader { scroller in
            ScrollView(.horizontal) {
                HStack(spacing: 12) {
                    ForEach(Array(batch.photos.enumerated()), id: \.element.id) { index, photo in
                        tile(photo, number: index + 1)
                    }
                }
                .padding(.horizontal, 16)
                .frame(height: 64)
            }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            .onChange(of: batch.previewed?.id) { _, id in
                if let id { withAnimation { scroller.scrollTo(id, anchor: .center) } }
            }
        }
        .overlay(alignment: .leading) {
            if batch.photos.isEmpty {
                Text("Each photo becomes its own item.\nAdd more photos to an item later.")
                    .font(.small)
                    .foregroundStyle(Color.muted)
                    .padding(.horizontal, 16)
            }
        }
        // Stays this tall when empty, so the grid below doesn't jump.
        .frame(height: 64)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    private func tile(_ photo: Batch.Photo, number: Int) -> some View {
        Button { batch.tap(photo.id) } label: {
            face(photo)
                .frame(width: 56, height: 56)
                .background(Color.blank)
                .clipShape(.rect(cornerRadius: 16))
                .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(.white, lineWidth: 2))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .background {
            RoundedRectangle(cornerRadius: 16).fill(.white)
                .shadow(color: .black.opacity(0.08), radius: 4, y: 2)
        }
        .accessibilityLabel(label(photo, number: number))
        .accessibilityAddTraits(photo.id == batch.previewed?.id ? .isSelected : [])
        .overlay(alignment: .topTrailing) { removeButton(photo, number: number) }
    }

    @ViewBuilder
    private func face(_ photo: Batch.Photo) -> some View {
        switch photo.state {
        case .loading:
            ProgressView()
        case .ready(let loaded):
            // Filling an empty view stops a wide photo stretching the tile.
            Color.clear.overlay {
                Image(uiImage: loaded.preview).resizable().scaledToFill()
            }
            .overlay(.white.opacity(photo.id == batch.previewed?.id ? 0.5 : 0))
        case .failed:
            Text("!")
                .font(.system(size: 22, weight: .bold))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.danger.opacity(0.72))
        }
    }

    private func label(_ photo: Batch.Photo, number: Int) -> String {
        switch photo.state {
        case .loading: "Photo \(number), loading"
        case .ready: "Preview photo \(number)"
        case .failed: "Photo \(number) couldn't load. Try again"
        }
    }

    private func removeButton(_ photo: Batch.Photo, number: Int) -> some View {
        Button { batch.remove(photo.id) } label: {
            Image(systemName: "xmark")
                .font(.system(size: 9, weight: .heavy))
                .foregroundStyle(.white)
                .frame(width: 22, height: 22)
                .background(Color.ink, in: .circle)
                .overlay(Circle().strokeBorder(Color.paper, lineWidth: 2))
                // Easier to tap than it looks, but clear of the middle of the photo.
                .padding(EdgeInsets(top: 14, leading: 8, bottom: 4, trailing: 6))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .offset(x: 12, y: -18)
        .accessibilityLabel("Remove photo \(number)")
    }
}
