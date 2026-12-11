import ImageIO
import PhotosUI
import SwiftUI
import UIKit

/// A photo that's ready to use.
struct LoadedPhoto: Equatable {
    private struct Unreadable: Error {}

    /// The whole photo, for uploading later.
    let original: PhotoFile
    /// A smaller copy to show on screen. A batch of full-size photos would use too much memory.
    let preview: UIImage

    init(original: PhotoFile, preview: UIImage) {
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
        self.init(original: try PhotoFile(original), preview: UIImage(cgImage: small))
    }

    /// The same photo with an even smaller preview, as a batch can have 50 extra photos.
    func withSmallPreview() -> LoadedPhoto {
        let size = preview.size
        let scale = 400 / max(size.width, size.height, 1)
        guard scale < 1,
            let small = preview.preparingThumbnail(
                of: CGSize(width: size.width * scale, height: size.height * scale))
        else { return self }
        return LoadedPhoto(original: original, preview: small)
    }

    /// Gets a photo from the library, which may mean downloading it from iCloud.
    static func load(_ pick: PhotosPickerItem) async throws -> LoadedPhoto {
        guard let original = try await pick.loadTransferable(type: Data.self) else {
            throw Unreadable()
        }
        return try LoadedPhoto(original)
    }
}

/// A photo in a temporary file, which is deleted once nothing is using it.
final class PhotoFile: Equatable, Sendable {
    let url: URL

    init(_ photo: Data) throws {
        url = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try photo.write(to: url)
    }

    deinit { try? FileManager.default.removeItem(at: url) }

    static func == (one: PhotoFile, other: PhotoFile) -> Bool { one === other }
}
