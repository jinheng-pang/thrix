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

    private var problems: [String] { edit.extraPhotos.compactMap(\.newPhoto).problemTexts }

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
                .accessibilityLabel(new.spokenName(extraPhoto: number))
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
        .overlay(alignment: .topTrailing) {
            RemovePhotoButton(number: number, inset: 5) { edit.removeExtraPhoto(photo.id) }
        }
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
/// phone or AWS. Offline, it keeps trying.
private struct KeptPhoto: View {
    let photo: UUID
    let item: Item
    let collection: ItemCollection

    @State private var image: UIImage?

    var body: some View {
        PhotoOrBlank(image: image)
            .task(id: photo) {
                while image == nil, !Task.isCancelled {
                    image = await collection.fullPhoto(photo, of: item)
                    if image == nil { try? await Task.sleep(for: .seconds(5)) }
                }
            }
    }
}
