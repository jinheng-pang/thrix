import PhotosUI
import SwiftUI

/// A button that asks whether photos should come from the camera or the library.
struct PhotoSourceMenu<Content: View>: View {
    @Binding var isOpeningCamera: Bool
    @Binding var isOpeningLibrary: Bool
    @ViewBuilder let label: Content

    var body: some View {
        Menu {
            Button("Take photo", systemImage: "camera") { isOpeningCamera = true }
                .disabled(!CameraView.isAvailable)
            Button("Choose from library", systemImage: "photo.on.rectangle") {
                isOpeningLibrary = true
            }
        } label: {
            label
        }
    }
}
