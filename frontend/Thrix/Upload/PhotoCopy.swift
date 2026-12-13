import ImageIO
import UniformTypeIdentifiers

/// A copy of a photo that's uploaded, named as the backend names them (its `Copy`).
enum PhotoCopy: String, Decodable, Sendable {
    /// The whole photo, kept for every photo.
    case full
    /// For the collection's grid, made only of main photos.
    case small

    struct Unconvertible: Error {}

    /// The most pixels any copy has on its long side.
    private static let longest = 3000
    /// The small copy fills a whole column of the grid (about 1,200 pixels wide on the
    /// biggest phones) without being stretched, whichever way the photo was taken.
    private static let smallShortSide = 1200

    /// The copy as a JPEG, turned the right way up, with nothing hidden in it such as
    /// where or on what it was taken. Smaller photos stay their size.
    func jpeg(of photo: PhotoFile) throws -> Data {
        guard let source = CGImageSourceCreateWithURL(photo.url as CFURL, nil),
            let stored = source.storedSize,
            let image = source.upright(longSide: longSide(width: stored.width, height: stored.height))
        else { throw Unconvertible() }

        let jpeg = NSMutableData()
        guard
            let destination = CGImageDestinationCreateWithData(
                jpeg, UTType.jpeg.identifier as CFString, 1, nil)
        else { throw Unconvertible() }
        // Even a photo of pure noise stays under the backend's 10 MB at this quality.
        let quality: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: 0.85]
        CGImageDestinationAddImage(destination, image, quality as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw Unconvertible() }
        return jpeg as Data
    }

    /// How many pixels the copy can have on its long side.
    private func longSide(width: Int, height: Int) -> Int {
        switch self {
        case .full:
            return Self.longest
        case .small:
            let long = max(width, height), short = max(1, min(width, height))
            let scaled = Double(long) * Double(Self.smallShortSide) / Double(short)
            return min(Self.longest, Int(scaled.rounded()))
        }
    }
}
