import PhotosUI
import SwiftUI

/// Where a batch starts: choosing photos, each of which becomes its own item.
struct NewItemPicker: View {
    let onClose: () -> Void

    @Environment(\.openURL) private var openURL
    @State private var batch = Batch(loadPick: LoadedPhoto.load)
    @State private var isTakingPhoto = false
    @State private var isPastPicking = false
    @State private var message: Message?

    private enum Message: Identifiable {
        case cameraIsOff, discard

        var id: Self { self }
    }

    var body: some View {
        NavigationStack {
            GeometryReader { screen in
                VStack(spacing: 12) {
                    header
                    preview.frame(height: min(232, screen.size.height * 0.3))
                    BatchRow(batch: batch)
                    cameraRow
                    library
                }
            }
            .background(Color.paper)
            .foregroundStyle(Color.ink)
            .ignoresSafeArea(.keyboard)
            .toolbar(.hidden)
            .navigationDestination(isPresented: $isPastPicking) {
                ComingSoonPage(title: "Upload")
            }
        }
        .fullScreenCover(isPresented: $isTakingPhoto) {
            CameraView { shot in
                if let shot { batch.addShot(shot) }
                isTakingPhoto = false
            }
            .ignoresSafeArea()
        }
        .sheet(item: $message) { message in
            switch message {
            case .cameraIsOff: cameraIsOffMessage
            case .discard: discardMessage
            }
        }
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

    private var cameraRow: some View {
        HStack(spacing: 12) {
            status.frame(maxWidth: .infinity, alignment: .leading)
            Button {
                Task {
                    if await CameraView.askForAccess() {
                        isTakingPhoto = true
                    } else {
                        message = .cameraIsOff
                    }
                }
            } label: {
                Label("Camera", systemImage: "camera")
            }
            .buttonStyle(
                PlainPillButtonStyle(font: .manrope(14, .semibold), height: 40, padding: 14)
            )
            .fixedSize()
            .disabled(!canUseCamera)
            .opacity(canUseCamera ? 1 : 0.4)
        }
        .padding(.horizontal, 16)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    private var canUseCamera: Bool { CameraView.isAvailable && !batch.isFull }

    @ViewBuilder
    private var status: some View {
        switch batch.failedCount {
        case 0:
            Text(
                batch.photos.isEmpty
                    ? "Up to \(Batch.limit) photos" : "\(batch.photos.count) of \(Batch.limit)"
            )
            .font(.manrope(14, .semibold))
            .foregroundStyle(Color.muted)
        case 1:
            ProblemLine(
                text: "1 photo couldn't load. Tap it to try again.", font: .manrope(13, .semibold))
        case let count:
            ProblemLine(
                text: "\(count) photos couldn't load. Tap them to try again.",
                font: .manrope(13, .semibold))
        }
    }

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
        .photosPickerAccessoryVisibility(.hidden, edges: .bottom)
        // Apple's grid ignores `disabled`, and would tick photos that can't be added.
        .allowsHitTesting(batch.mostPicks > 0)
        .accessibilityHidden(batch.mostPicks == 0)
        .opacity(batch.mostPicks > 0 ? 1 : 0.5)
        .background(.white)
        .clipShape(.rect(topLeadingRadius: 20, topTrailingRadius: 20))
        .ignoresSafeArea(edges: .bottom)
    }

    private var cameraIsOffMessage: some View {
        MessageSheet(
            title: "Camera access is off",
            text: "Turn it on in Settings to take photos here. "
                + "You can still pick photos from your library."
        ) {
            Button("Open Settings") {
                message = nil
                if let settings = URL(string: UIApplication.openSettingsURLString) {
                    openURL(settings)
                }
            }
            .buttonStyle(MainButtonStyle(height: 56))
            Button("Not now") { message = nil }
                .buttonStyle(PlainPillButtonStyle(font: .button, height: 56, border: .clear))
        }
    }

    private var discardMessage: some View {
        MessageSheet(
            title: "Discard your photos?",
            text: "Photos taken here aren't saved to your phone, so they'll be gone for good."
        ) {
            Button("Discard", role: .destructive, action: onClose)
                .buttonStyle(
                    PlainPillButtonStyle(
                        font: .button, height: 56, color: .danger, border: .dangerOutline))
            Button("Keep picking") { message = nil }
                .buttonStyle(PlainPillButtonStyle(font: .button, height: 56, border: .clear))
        }
    }

    private func close() {
        if batch.hasShots {
            message = .discard
        } else {
            onClose()
        }
    }
}

#if DEBUG
#Preview { NewItemPicker {} }
#endif
