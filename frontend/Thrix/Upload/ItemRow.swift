import SwiftUI

/// A thumbnail for each item in a batch. Tap one to select it.
struct ItemRow: View {
    let items: [NewItem]
    let selected: NewItem
    let onSelect: (NewItem) -> Void

    var body: some View {
        ScrollViewReader { scroller in
            ScrollView(.horizontal) {
                HStack(spacing: 10) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        thumbnail(item, number: index + 1)
                    }
                }
                .padding(.horizontal, 20)
                // Room for the shadows.
                .padding(.vertical, 4)
            }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            .scrollClipDisabled()
            .onChange(of: selected.id) { _, id in
                withAnimation { scroller.scrollTo(id, anchor: .center) }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func thumbnail(_ item: NewItem, number: Int) -> some View {
        let isSelected = item === selected
        return Button { onSelect(item) } label: {
            PhotoFace(
                photo: item.mainPhoto, hasProblem: item.hasProblem, isSelected: isSelected
            )
                .frame(width: 64, height: 64)
                .clipShape(.rect(cornerRadius: 20))
                .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(.white, lineWidth: 2))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .background {
            RoundedRectangle(cornerRadius: 20).fill(.white)
                .shadow(color: .black.opacity(0.08), radius: 5, y: 4)
        }
        .accessibilityLabel(label(item, number: number))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func label(_ item: NewItem, number: Int) -> String {
        if item.hasProblem { return "Item \(number), needs fixing" }
        switch item.mainPhoto.check {
        case _ where item.mainPhoto.state == .loading: return "Item \(number), loading"
        case .checking: return "Item \(number), checking"
        default: return "Item \(number)"
        }
    }
}

/// A small photo that fills its space, showing how loading and checking it went.
struct PhotoFace: View {
    let photo: NewPhoto
    let hasProblem: Bool
    var isSelected = false

    var body: some View {
        Color.blank
            // Filling a plain colour stops a wide photo stretching the space.
            .overlay {
                if let loaded = photo.loaded {
                    Image(uiImage: loaded.preview).resizable().scaledToFill()
                }
            }
            .overlay(.white.opacity(isSelected ? 0.5 : 0))
            .overlay {
                if hasProblem {
                    Text("!")
                        .font(.manrope(22, .bold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Color.danger.opacity(0.55))
                } else if photo.state == .loading {
                    ProgressView()
                } else if photo.check == .checking {
                    ProgressView()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(.white.opacity(0.65))
                }
            }
            .clipped()
    }
}
