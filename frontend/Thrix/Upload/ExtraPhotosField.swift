import PhotosUI
import SwiftUI

/// An item's extra photos, in one row.
struct ExtraPhotosField: View {
    @Bindable var item: NewItem

    @State private var isOpeningCamera = false
    @State private var isOpeningLibrary = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            FieldHeading("More photos")
            HStack(spacing: 8) {
                ForEach(Array(item.extraPhotos.enumerated()), id: \.element.id) { index, photo in
                    tile(photo, number: index + 1)
                }
                if !item.isFull { addButton }
            }
            ForEach(problems, id: \.self) { ProblemLine(text: $0) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .camera(isOpening: $isOpeningCamera, onShot: item.addExtraShot)
        .photosPicker(
            isPresented: $isOpeningLibrary, selection: $item.extraPicks,
            // Zero would mean no limit.
            maxSelectionCount: max(1, item.mostExtraPicks), selectionBehavior: .ordered,
            matching: .images,
            // Ticks the photos already added. Doesn't ask for access.
            photoLibrary: .shared()
        )
    }

    /// What's wrong with the photos, saying each thing once.
    private var problems: [String] {
        item.extraPhotos.compactMap(\.problemText).reduce(into: []) { texts, text in
            if !texts.contains(text) { texts.append(text) }
        }
    }

    private func tile(_ photo: NewPhoto, number: Int) -> some View {
        Button(action: photo.loadAgain) {
            PhotoFace(photo: photo, hasProblem: photo.hasProblem)
                .clipShape(.rect(cornerRadius: 16))
                .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(.white, lineWidth: 3))
                .modifier(TileSize())
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        // There's nothing to tap unless it failed to load.
        .allowsHitTesting(photo.state == .failed)
        .background {
            RoundedRectangle(cornerRadius: 16).fill(.white)
                .shadow(color: .black.opacity(0.06), radius: 5, y: 4)
        }
        .accessibilityLabel(label(photo, number: number))
        .overlay(alignment: .topTrailing) { removeButton(photo, number: number) }
    }

    private func removeButton(_ photo: NewPhoto, number: Int) -> some View {
        Button { item.removeExtraPhoto(photo.id) } label: {
            Image(systemName: "xmark")
                .font(.system(size: 10, weight: .heavy))
                .foregroundStyle(.white)
                .frame(width: 22, height: 22)
                .background(Color.ink.opacity(0.6), in: .circle)
                // Easier to tap than it looks.
                .padding(EdgeInsets(top: 4, leading: 12, bottom: 12, trailing: 4))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Remove extra photo \(number)")
    }

    private func label(_ photo: NewPhoto, number: Int) -> String {
        let name = "Extra photo \(number)"
        if photo.state == .failed { return "\(name) couldn't load. Try again" }
        if photo.hasProblem { return "\(name), needs fixing" }
        if photo.state == .loading { return "\(name), loading" }
        return photo.check == .checking ? "\(name), checking" : name
    }

    private var addButton: some View {
        PhotoSourceMenu(isOpeningCamera: $isOpeningCamera, isOpeningLibrary: $isOpeningLibrary) {
            RoundedRectangle(cornerRadius: 16)
                .strokeBorder(Color.line, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                .overlay {
                    Image(systemName: "plus")
                        .font(.system(size: 20, weight: .medium))
                        .foregroundStyle(Color.muted)
                }
                .modifier(TileSize())
                .contentShape(.rect)
        }
        .accessibilityLabel("Add more photos of this item")
    }
}

/// Five fit in one row, even on a small phone.
struct TileSize: ViewModifier {
    func body(content: Content) -> some View {
        content
            .aspectRatio(1, contentMode: .fit)
            .frame(maxWidth: 63)
    }
}

extension NewPhoto {
    /// What's wrong with it, under the photos.
    var problemText: String? {
        if state == .failed { return "Couldn't load. Tap ! to retry" }
        if case .failed(let problem) = check { return problem.message }
        return nil
    }
}
