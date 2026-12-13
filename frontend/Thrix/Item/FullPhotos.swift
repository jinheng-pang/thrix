import UIKit

/// Photos full size, kept where iOS can clear them when it needs space, so an item opens
/// quickly again. Signing out wipes them with the rest of the phone's copy.
@MainActor
final class FullPhotos {
    private let folder: URL

    init(folder: URL) {
        self.folder = folder
    }

    /// The cache the app keeps, in the folder iOS may clear.
    static var live: FullPhotos {
        FullPhotos(folder: .cachesDirectory.appending(path: "FullPhotos"))
    }

    func keep(_ jpeg: Data, of photo: UUID) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? jpeg.write(to: file(photo), options: .atomic)
    }

    /// Lets go of these, as when their item is deleted.
    func remove(_ photos: [UUID]) {
        for photo in photos { try? FileManager.default.removeItem(at: file(photo)) }
    }

    /// The photo, ready to draw, or nil if it isn't kept.
    func photo(_ photo: UUID) async -> UIImage? {
        let file = file(photo)
        // Reading and decoding a full-size photo is too slow to do while swiping.
        return await Task.detached(priority: .userInitiated) {
            await UIImage(contentsOfFile: file.path(percentEncoded: false))?.byPreparingForDisplay()
        }.value
    }

    private func file(_ photo: UUID) -> URL {
        folder.appending(path: "\(photo.uuidString.lowercased()).jpg")
    }
}
