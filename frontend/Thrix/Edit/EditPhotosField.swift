import PhotosUI
import SwiftUI

/// The extra photos on the edit page: the ones the item has, which load from the phone or
/// AWS, and new ones, which are checked.
struct EditPhotosField: View {
    @Bindable var edit: ItemEdit
    let collection: ItemCollection

    @State private var isOpeningCamera = false
    @State private var isOpeningLibrary = false

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 10), count: 4)

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                FieldHeading("More photos")
                Spacer()
                Text("Not prettified").font(.manrope(12, .medium)).foregroundStyle(Color.muted)
            }
            LazyVGrid(columns: columns, spacing: 10) {
                ForEach(Array(edit.extraPhotos.enumerated()), id: \.element.id) { index, photo in
                    tile(photo, number: index + 1)
                }
                if !edit.isFull { addButton }
            }
            ForEach(problems, id: \.self) { ProblemLine(text: $0) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .camera(isOpening: $isOpeningCamera, onShot: edit.addExtraShot)
        .photosPicker(
            isPresented: $isOpeningLibrary, selection: $edit.extraPicks,
            // Zero would mean no limit.
            maxSelectionCount: max(1, edit.mostExtraPicks), selectionBehavior: .ordered,
            matching: .images,
            // Ticks the photos already added. Doesn't ask for access.
            photoLibrary: .shared()
        )
    }

    /// What's wrong with the new photos, saying each thing once.
    private var problems: [String] {
        edit.extraPhotos.compactMap(\.newPhoto?.problemText).reduce(into: []) { texts, text in
            if !texts.contains(text) { texts.append(text) }
        }
    }

    @ViewBuilder
    private func tile(_ photo: ItemEdit.ExtraPhoto, number: Int) -> some View {
        Group {
            switch photo {
            case .kept(let id):
                KeptPhoto(photo: id, item: edit.item, collection: collection)
                    .accessibilityLabel("Extra photo \(number)")
            case .new(let new):
                Button(action: new.loadAgain) {
                    PhotoFace(photo: new, hasProblem: new.hasProblem).contentShape(.rect)
                }
                .buttonStyle(.plain)
                // There's nothing to tap unless it failed to load.
                .allowsHitTesting(new.state == .failed)
                .accessibilityLabel(label(new, number: number))
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .clipShape(.rect(cornerRadius: 20))
        .overlay {
            RoundedRectangle(cornerRadius: 20)
                .strokeBorder(photo.newPhoto?.hasProblem == true ? Color.danger : .white, lineWidth: 3)
        }
        .background {
            RoundedRectangle(cornerRadius: 20).fill(.white)
                .shadow(color: .black.opacity(0.06), radius: 5, y: 4)
        }
        .overlay(alignment: .topTrailing) { removeButton(photo.id, number: number) }
    }

    private func removeButton(_ id: UUID, number: Int) -> some View {
        Button { edit.removeExtraPhoto(id) } label: {
            Image(systemName: "xmark")
                .font(.system(size: 10, weight: .heavy))
                .foregroundStyle(.white)
                .frame(width: 22, height: 22)
                .background(Color.ink.opacity(0.6), in: .circle)
                // Easier to tap than it looks.
                .padding(EdgeInsets(top: 5, leading: 12, bottom: 12, trailing: 5))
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
            RoundedRectangle(cornerRadius: 20)
                .fill(.white)
                .strokeBorder(Color.line, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                .overlay {
                    Image(systemName: "plus")
                        .font(.system(size: 22, weight: .medium))
                        .foregroundStyle(Color.ink)
                }
                .aspectRatio(1, contentMode: .fit)
                .contentShape(.rect)
        }
        .accessibilityLabel("Add more photos")
    }
}

/// A photo the item has already. A blank tile until it's loaded, full size from the
/// phone or AWS.
private struct KeptPhoto: View {
    let photo: UUID
    let item: Item
    let collection: ItemCollection

    @State private var image: UIImage?

    var body: some View {
        Color.blank
            .overlay {
                if let image { Image(uiImage: image).resizable().scaledToFill() }
            }
            .clipped()
            .task(id: photo) { image = await collection.fullPhoto(photo, of: item) }
    }
}
