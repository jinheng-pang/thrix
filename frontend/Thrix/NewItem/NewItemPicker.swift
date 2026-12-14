import PhotosUI
import SwiftUI

/// Where a batch starts: choosing photos, each of which becomes its own item.
struct NewItemPicker: View {
    let collection: ItemCollection
    let onClose: () -> Void
    let onSaved: () -> Void

    @State private var batch: Batch
    @State private var isOpeningCamera = false
    @State private var isPastPicking = false
    @State private var isDiscarding = false

    /// `haul` is where the batch starts, such as the haul whose page it was opened from.
    /// Nil leaves that to the upload page.
    init(
        collection: ItemCollection, startingOn haul: Haul? = nil,
        onClose: @escaping () -> Void, onSaved: @escaping () -> Void
    ) {
        self.collection = collection
        self.onClose = onClose
        self.onSaved = onSaved
        _batch = State(
            initialValue: Batch(
                loadPick: LoadedPhoto.load, checkPhoto: LoadedPhoto.check,
                saveItems: { try await collection.save($0, progress: $1) }, startingOn: haul))
    }

    var body: some View {
        NavigationStack {
            GeometryReader { screen in
                VStack(spacing: 12) {
                    header
                    preview.frame(height: min(232, screen.size.height * 0.3))
                    library
                }
            }
            .background(Color.paper)
            .foregroundStyle(Color.ink)
            .ignoresSafeArea(.keyboard)
            .toolbar(.hidden)
            .navigationDestination(isPresented: $isPastPicking) {
                UploadPage(batch: batch, collection: collection, onSaved: onSaved)
            }
        }
        .camera(isOpening: $isOpeningCamera, onShot: batch.addShot)
        .sheet(isPresented: $isDiscarding) { discardMessage }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Button(action: close) { Image(systemName: "xmark") }
                .buttonStyle(IconButtonStyle())
                .accessibilityLabel("Close")
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(batch.photos.count > 1 ? "New items" : "New item")
                .font(.title20)
                .fixedSize()
                .accessibilityAddTraits(.isHeader)
            Button(nextLabel) { isPastPicking = true }
                .buttonStyle(MainButtonStyle(font: .manrope(14, .bold), height: 46, padding: 14))
                .fixedSize()
                .disabled(!batch.canContinue)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.horizontal, 16)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }

    private var nextLabel: String {
        switch batch.photos.count {
        case 0: "Next"
        case 1: "Next · 1 item"
        case let count: "Next · \(count) items"
        }
    }

    private var preview: some View {
        Color.blank
            .overlay {
                switch batch.previewed?.state {
                case nil: previewNote("Tap photos to add them")
                case .loading: ProgressView()
                case .ready(let loaded):
                    Image(uiImage: loaded.preview)
                        .resizable()
                        .scaledToFill()
                        .accessibilityLabel("Preview")
                case .failed: previewNote("This photo couldn't load")
                }
            }
            .clipped()
            .allowsHitTesting(false)
            .overlay(alignment: .top) { if batch.hasFailed { failedNote } }
            .overlay(alignment: .bottom) {
                HStack(spacing: 8) {
                    BatchRow(batch: batch)
                    cameraButton
                }
                .padding(.trailing, 16)
                .padding(.bottom, 10)
            }
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    private var failedNote: some View {
        ProblemLine(text: "Couldn't load. Tap ! to retry", font: .manrope(13, .semibold))
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background(.white, in: .capsule)
            .padding(.top, 12)
    }

    private func previewNote(_ text: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: "photo")
                .font(.system(size: 26))
                .accessibilityHidden(true)
            Text(text).font(.body15)
        }
        .foregroundStyle(Color.muted)
    }

    private var cameraButton: some View {
        Button {
            isOpeningCamera = true
        } label: {
            Image(systemName: "camera")
        }
        .buttonStyle(IconButtonStyle(size: 56))
        .accessibilityLabel("Camera")
        .disabled(!canUseCamera)
        .opacity(canUseCamera ? 1 : 0.4)
    }

    private var canUseCamera: Bool { CameraView.isAvailable && !batch.isFull }

    private var library: some View {
        PhotosPicker(
            selection: $batch.picks,
            // Zero would mean no limit.
            maxSelectionCount: max(1, batch.mostPicks),
            selectionBehavior: .continuousAndOrdered,
            matching: .images,
            // Lets × deselect a photo. Doesn't ask for access.
            photoLibrary: .shared()
        ) {
            Text("Photos")
        }
        .photosPickerStyle(.inline)
        .photosPickerDisabledCapabilities([.selectionActions, .search])
        // Hides Apple's "Select up to 10 photos", along with its tabs.
        .photosPickerAccessoryVisibility(.hidden)
        // Apple's grid ignores `disabled`, and would tick photos that can't be added.
        .allowsHitTesting(batch.mostPicks > 0)
        .accessibilityHidden(batch.mostPicks == 0)
        .opacity(batch.mostPicks > 0 ? 1 : 0.5)
        .background(.white)
        .clipShape(.rect(topLeadingRadius: 20, topTrailingRadius: 20))
        .ignoresSafeArea(edges: .bottom)
    }

    private var discardMessage: some View {
        MessageSheet(
            title: batch.hasAdditions ? "Discard your items?" : "Discard your photos?",
            text: batch.hasAdditions
                ? "Photos taken here and anything you've added will be gone for good."
                : "Photos taken here aren't saved to your phone, so they'll be gone for good."
        ) {
            Button("Discard", role: .destructive, action: onClose)
                .buttonStyle(
                    PlainPillButtonStyle(
                        font: .button, height: 56, color: .danger, border: .dangerOutline))
            Button(batch.hasAdditions ? "Keep going" : "Keep picking") { isDiscarding = false }
                .buttonStyle(PlainPillButtonStyle(font: .button, height: 56, border: .clear))
        }
    }

    private func close() {
        if batch.hasShots || batch.hasAdditions {
            isDiscarding = true
        } else {
            onClose()
        }
    }
}

#if DEBUG
#Preview { NewItemPicker(collection: .preview { SampleItems.all }, onClose: {}, onSaved: {}) }
#endif
