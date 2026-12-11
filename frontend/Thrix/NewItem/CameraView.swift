import AVFoundation
import SwiftUI
import UIKit

/// Apple's built-in camera, for one photo. The photo isn't saved to the phone's library.
struct CameraView: UIViewControllerRepresentable {
    /// Called when the camera should close, with a photo unless they cancelled.
    let onFinish: (LoadedPhoto?) -> Void

    /// Asking `UIImagePickerController` instead would say yes even in the simulator.
    static var isAvailable: Bool { AVCaptureDevice.default(for: .video) != nil }

    /// Asks for camera access the first time. After that, gives the answer they chose.
    static func askForAccess() async -> Bool {
        await AVCaptureDevice.requestAccess(for: .video)
    }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let camera = UIImagePickerController()
        camera.sourceType = .camera
        camera.delegate = context.coordinator
        return camera
    }

    func updateUIViewController(_ camera: UIImagePickerController, context: Context) {
        context.coordinator.onFinish = onFinish
    }

    func makeCoordinator() -> Coordinator { Coordinator(onFinish: onFinish) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate,
        UINavigationControllerDelegate
    {
        var onFinish: (LoadedPhoto?) -> Void

        init(onFinish: @escaping (LoadedPhoto?) -> Void) { self.onFinish = onFinish }

        func imagePickerController(
            _ camera: UIImagePickerController,
            didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]
        ) {
            let shot = (info[.originalImage] as? UIImage)?.jpegData(compressionQuality: 0.9)
            onFinish(shot.flatMap { try? LoadedPhoto($0) })
        }

        func imagePickerControllerDidCancel(_ camera: UIImagePickerController) {
            onFinish(nil)
        }
    }
}

extension View {
    /// Opens the camera when `isOpening` is set, asking for access first.
    func camera(isOpening: Binding<Bool>, onShot: @escaping (LoadedPhoto) -> Void) -> some View {
        modifier(CameraOpener(isOpening: isOpening, onShot: onShot))
    }
}

private struct CameraOpener: ViewModifier {
    @Binding var isOpening: Bool
    let onShot: (LoadedPhoto) -> Void

    @Environment(\.openURL) private var openURL
    @State private var isOpen = false
    @State private var isAccessOff = false

    func body(content: Content) -> some View {
        content
            .onChange(of: isOpening) {
                guard isOpening else { return }
                Task {
                    if await CameraView.askForAccess() { isOpen = true } else { isAccessOff = true }
                    isOpening = false
                }
            }
            .fullScreenCover(isPresented: $isOpen) {
                CameraView { shot in
                    if let shot { onShot(shot) }
                    isOpen = false
                }
                .ignoresSafeArea()
            }
            .sheet(isPresented: $isAccessOff) { accessIsOffMessage }
    }

    private var accessIsOffMessage: some View {
        MessageSheet(
            title: "Camera access is off",
            text: "Turn it on in Settings to take photos here. "
                + "You can still pick photos from your library."
        ) {
            Button("Open Settings") {
                isAccessOff = false
                if let settings = URL(string: UIApplication.openSettingsURLString) {
                    openURL(settings)
                }
            }
            .buttonStyle(MainButtonStyle(height: 56))
            Button("Not now") { isAccessOff = false }
                .buttonStyle(PlainPillButtonStyle(font: .button, height: 56, border: .clear))
        }
    }
}
