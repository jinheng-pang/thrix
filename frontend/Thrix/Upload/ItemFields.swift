import PhotosUI
import SwiftUI

/// Everything about one item: its main photo, extra photos and notes.
struct ItemFields: View {
    /// The places the page can scroll to.
    enum Part: Hashable {
        case mainPhoto, extraPhotos, notes
    }

    @Bindable var item: NewItem
    let batch: Batch
    let scroller: ScrollViewProxy
    let isTyping: FocusState<Bool>.Binding
    let onRemove: () -> Void

    @State private var isTakingExtra = false
    @State private var isPickingExtras = false
    @State private var isTakingReplacement = false
    @State private var isPickingReplacement = false
    @State private var replacement: PhotosPickerItem?
    @State private var isAlreadyInBatch = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 6) {
                        if batch.items.count > 1 { numberAndRemove }
                        mainPhoto
                    }
                    if item.mainPhoto.hasProblem { mainPhotoProblem }
                }
                .id(Part.mainPhoto)
                extraPhotos.id(Part.extraPhotos)
                notes.id(Part.notes)
            }
            .padding(.horizontal, 20)
            // Clear of the fade at the bottom of the page.
            .padding(.bottom, 50)
        }
        .scrollDismissesKeyboard(.interactively)
        .camera(isOpening: $isTakingExtra) { item.addExtraShot($0) }
        .camera(isOpening: $isTakingReplacement) { shot in
            isAlreadyInBatch = false
            batch.replacePhoto(of: item, withShot: shot)
        }
        .photosPicker(
            isPresented: $isPickingExtras, selection: $item.extraPicks,
            // Zero would mean no limit.
            maxSelectionCount: max(1, item.mostExtraPicks), selectionBehavior: .ordered,
            matching: .images,
            // Knows which photos are already chosen. Doesn't ask for access.
            photoLibrary: .shared()
        )
        .background {
            // Apple's pickers clash if they share a view.
            Color.clear.photosPicker(
                isPresented: $isPickingReplacement, selection: $replacement, matching: .images,
                photoLibrary: .shared())
        }
        .onChange(of: replacement) { _, pick in
            guard let pick else { return }
            isAlreadyInBatch = !batch.replacePhoto(of: item, with: pick)
            replacement = nil
        }
    }

    // MARK: Main photo

    private var numberAndRemove: some View {
        HStack {
            Text("Item \(number) of \(batch.items.count)").font(.body15)
            Spacer()
            Button(action: onRemove) {
                Label("Remove", systemImage: "trash")
                    .font(.manrope(14, .semibold))
                    .foregroundStyle(Color.muted)
                    .frame(minHeight: 44)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Remove item \(number)")
        }
    }

    private var number: Int {
        (batch.items.firstIndex { $0 === item } ?? 0) + 1
    }

    private var mainPhoto: some View {
        let isBad = item.mainPhoto.hasProblem
        return Color.blank
            .overlay {
                switch item.mainPhoto.state {
                case .loading: ProgressView()
                case .ready(let loaded):
                    Image(uiImage: loaded.preview)
                        .resizable()
                        .scaledToFill()
                        .accessibilityLabel("Main photo")
                case .failed: EmptyView()
                }
            }
            .frame(height: 330)
            .clipShape(.rect(cornerRadius: 24))
            .allowsHitTesting(false)
            .overlay {
                RoundedRectangle(cornerRadius: 24)
                    .strokeBorder(isBad ? Color.danger : .white, lineWidth: 4)
            }
            .overlay(alignment: .topLeading) { mainPhotoBadge.padding(12) }
            .background {
                RoundedRectangle(cornerRadius: 24).fill(.white)
                    .shadow(color: .black.opacity(0.06), radius: 5, y: 2)
            }
            .overlay { if item.mainPhoto.state == .failed { loadAgainButton } }
    }

    @ViewBuilder
    private var mainPhotoBadge: some View {
        if item.mainPhoto.hasProblem {
            Text("!")
                .font(.manrope(18, .bold))
                .foregroundStyle(.white)
                .frame(width: 32, height: 32)
                .background(Color.danger, in: .circle)
                .accessibilityLabel("Needs fixing")
        } else if item.mainPhoto.check == .checking {
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("Checking photo…").font(.manrope(12, .bold))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(.white.opacity(0.92), in: .capsule)
            .accessibilityElement(children: .combine)
        }
    }

    private var loadAgainButton: some View {
        Button(action: item.mainPhoto.loadAgain) {
            Text("!")
                .font(.manrope(30, .bold))
                .foregroundStyle(Color.danger)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Main photo couldn't load. Try again")
    }

    private var mainPhotoProblem: some View {
        VStack(alignment: .leading, spacing: 14) {
            ProblemLine(text: item.mainPhoto.problemText, font: .label)
            PhotoSourceMenu(
                onCamera: { isTakingReplacement = true }, onLibrary: { isPickingReplacement = true }
            ) {
                Text("Replace photo")
                    .font(.manrope(14, .bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 18)
                    .frame(minHeight: 44)
                    .background(Color.ink, in: .capsule)
            }
            if isAlreadyInBatch { ProblemLine(text: "That photo is already in this batch.") }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(.white, in: .rect(cornerRadius: 20))
    }

    // MARK: Extra photos

    private var extraPhotos: some View {
        VStack(alignment: .leading, spacing: 8) {
            heading("More photos")
            HStack(spacing: 8) {
                ForEach(Array(item.extraPhotos.enumerated()), id: \.element.id) { index, photo in
                    extraPhoto(photo, number: index + 1)
                }
                if !item.isFull { addExtraButton }
            }
            ForEach(extraPhotoProblems, id: \.self) { ProblemLine(text: $0) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// What's wrong with the extra photos, saying each thing once.
    private var extraPhotoProblems: [String] {
        item.extraPhotos.filter(\.hasProblem).map(\.problemText).reduce(into: []) { texts, text in
            if !texts.contains(text) { texts.append(text) }
        }
    }

    private func extraPhoto(_ photo: NewPhoto, number: Int) -> some View {
        Button(action: photo.loadAgain) {
            PhotoFace(photo: photo, hasProblem: photo.hasProblem)
                .clipShape(.rect(cornerRadius: 16))
                .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(.white, lineWidth: 3))
                .modifier(ExtraPhotoSize())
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
        .overlay(alignment: .topTrailing) {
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
    }

    private func label(_ photo: NewPhoto, number: Int) -> String {
        if photo.state == .failed { return "Extra photo \(number) couldn't load. Try again" }
        if photo.hasProblem { return "Extra photo \(number), needs fixing" }
        if photo.state == .loading { return "Extra photo \(number), loading" }
        return "Extra photo \(number)" + (photo.check == .checking ? ", checking" : "")
    }

    private var addExtraButton: some View {
        PhotoSourceMenu(
            onCamera: { isTakingExtra = true }, onLibrary: { isPickingExtras = true }
        ) {
            RoundedRectangle(cornerRadius: 16)
                .strokeBorder(Color.line, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                .overlay {
                    Image(systemName: "plus")
                        .font(.system(size: 20, weight: .medium))
                        .foregroundStyle(Color.muted)
                }
                .modifier(ExtraPhotoSize())
                .contentShape(.rect)
        }
        .accessibilityLabel("Add more photos of this item")
    }

    // MARK: Notes

    private var notes: some View {
        VStack(alignment: .leading, spacing: 8) {
            heading("Notes")
            TextField(
                "Notes", text: $item.notes,
                prompt: Text("Where you found it, price, size…").foregroundStyle(Color.muted),
                axis: .vertical
            )
            .font(.body15)
            .lineLimit(3...)
            .focused(isTyping)
            .padding(14)
            .background(.white, in: .rect(cornerRadius: 16))
            .overlay {
                RoundedRectangle(cornerRadius: 16)
                    .strokeBorder(isTyping.wrappedValue ? Color.ink : .line)
            }
            // The space around the words is part of the box too.
            .contentShape(.rect)
            .onTapGesture { isTyping.wrappedValue = true }
        }
        .onChange(of: item.notes) { old, new in
            item.trimNotes()
            // While adding to the end, rather than changing the middle.
            if isTyping.wrappedValue, new.hasPrefix(old) {
                scroller.scrollTo(Part.notes, anchor: .bottom)
            }
        }
    }

    private func heading(_ text: String) -> some View {
        Text(text)
            .font(.label)
            .accessibilityAddTraits(.isHeader)
    }
}

/// Five fit in one row, even on a small phone.
private struct ExtraPhotoSize: ViewModifier {
    func body(content: Content) -> some View {
        content
            .aspectRatio(1, contentMode: .fit)
            .frame(maxWidth: 63)
    }
}

/// A button that asks where a photo should come from.
private struct PhotoSourceMenu<Content: View>: View {
    let onCamera: () -> Void
    let onLibrary: () -> Void
    @ViewBuilder let label: Content

    var body: some View {
        Menu {
            Button("Take photo", systemImage: "camera", action: onCamera)
                .disabled(!CameraView.isAvailable)
            Button("Choose from library", systemImage: "photo.on.rectangle", action: onLibrary)
        } label: {
            label
        }
    }
}

private extension NewPhoto {
    /// What's wrong with it, in words.
    var problemText: String {
        if case .failed(let problem) = check { return problem.message }
        return "Couldn't load. Tap ! to retry"
    }
}
