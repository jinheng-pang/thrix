import ImageIO
import UniformTypeIdentifiers

/// A copy of a photo that's uploaded, named as the backend names them.
enum PhotoCopy {
    /// The original we keep, for every photo.
    case full
    /// For the collection's grid, made only of main photos. Sharp even in one column.
    case small

    struct Unreadable: Error {}

    /// How many pixels it can have on its long side. Smaller photos stay their size.
    var longSide: Int {
        switch self {
        case .full: 3000
        case .small: 1200
        }
    }

    /// The copy as a JPEG, turned the right way up, with nothing hidden in it such as
    /// where or on what it was taken.
    func jpeg(of photo: PhotoFile) throws -> Data {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            // Turns it as its orientation tag says, so the tag isn't needed.
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: longSide,
        ]
        // Only the pixels come out of this, none of the details stored with them.
        guard let source = CGImageSourceCreateWithURL(photo.url as CFURL, nil),
            let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        else { throw Unreadable() }

        let jpeg = NSMutableData()
        guard
            let destination = CGImageDestinationCreateWithData(
                jpeg, UTType.jpeg.identifier as CFString, 1, nil)
        else { throw Unreadable() }
        let quality: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: 0.85]
        CGImageDestinationAddImage(destination, image, quality as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw Unreadable() }
        return jpeg as Data
    }
}
