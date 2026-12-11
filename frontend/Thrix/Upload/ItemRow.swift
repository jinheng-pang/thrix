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
        return "Item \(number)" + (item.mainPhoto.check == .checking ? ", checking" : "")
    }
}
