import ImageIO
import PhotosUI
import SwiftUI
import UIKit

/// A photo that's ready to use.
struct LoadedPhoto: Equatable {
    private struct Unreadable: Error {}

    /// The whole photo, for uploading later.
    let original: Data
    /// A smaller copy to show on screen. Ten full-size photos would use too much memory.
    let preview: UIImage

    init(original: Data, preview: UIImage) {
        self.original = original
        self.preview = preview
    }

    init(_ original: Data) throws {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 1600,
        ]
        guard let source = CGImageSourceCreateWithData(original as CFData, nil),
            let small = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        else { throw Unreadable() }
        self.init(original: original, preview: UIImage(cgImage: small))
    }

    /// Gets a photo from the library, which may mean downloading it from iCloud.
    static func load(_ pick: PhotosPickerItem) async throws -> LoadedPhoto {
        guard let original = try await pick.loadTransferable(type: Data.self) else {
            throw Unreadable()
        }
        return try LoadedPhoto(original)
    }
}
