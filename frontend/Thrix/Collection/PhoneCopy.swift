import UIKit

/// The phone's copy of the collection, so it can be browsed offline: a list of items, a
/// list of their hauls and a small photo of each item, as plain files in one folder. Signing out wipes the folder even
/// while it's in use, so a read just finds nothing (docs/adr/0003).
@MainActor
final class PhoneCopy {
    private let folder: URL

    init(folder: URL) {
        self.folder = folder
    }

    /// The copy the app keeps, in the folder iOS never clears by itself.
    static var live: PhoneCopy {
        PhoneCopy(folder: .applicationSupportDirectory.appending(path: "Collection"))
    }

    private var list: URL { folder.appending(path: "items.json") }
    private var haulList: URL { folder.appending(path: "hauls.json") }
    private var photos: URL { folder.appending(path: "photos") }

    /// Every item and haul, or nil if the phone has no copy. A copy an older version of the
    /// app kept, from before hauls, doesn't count: it's fetched again.
    func collection() -> (items: [SavedItem], hauls: [Haul])? {
        guard let items = try? Data(contentsOf: list), let hauls = try? Data(contentsOf: haulList) else {
            return nil
        }
        guard let items = try? JSONDecoder().decode([SavedItem].self, from: items),
            let hauls = try? JSONDecoder().decode([Haul].self, from: hauls)
        else { return nil }
        return (items, hauls)
    }

    /// Keeps these as the collection, and lets go of the photos of items it no longer has.
    func keep(_ items: [SavedItem], hauls: [Haul]) {
        guard let data = try? JSONEncoder().encode(items),
            let haulData = try? JSONEncoder().encode(hauls)
        else { return }
        try? FileManager.default.createDirectory(at: photos, withIntermediateDirectories: true)
        // Hauls first, so items are never kept without theirs.
        try? haulData.write(to: haulList, options: .atomic)
        try? data.write(to: list, options: .atomic)

        let kept = Set(items.map { photoFile($0.mainPhoto).lastPathComponent })
        // Not percent-encoded: the phone's folder is "Application Support", with a space.
        let folder = photos.path(percentEncoded: false)
        let files = (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []
        for file in files where !kept.contains(file) {
            try? FileManager.default.removeItem(at: photos.appending(path: file))
        }
    }

    /// A main photo's small copy, as a JPEG.
    func keepPhoto(_ jpeg: Data, of mainPhoto: UUID) {
        try? FileManager.default.createDirectory(at: photos, withIntermediateDirectories: true)
        try? jpeg.write(to: photoFile(mainPhoto), options: .atomic)
    }

    /// A main photo's small copy, ready to draw, or nil if it isn't on the phone.
    func photo(_ mainPhoto: UUID) async -> UIImage? {
        let file = photoFile(mainPhoto)
        // Reading and decoding a photo is too slow to do while scrolling.
        return await Task.detached(priority: .userInitiated) {
            await UIImage(contentsOfFile: file.path(percentEncoded: false))?.byPreparingForDisplay()
        }.value
    }

    private func photoFile(_ mainPhoto: UUID) -> URL {
        photos.appending(path: "\(mainPhoto.uuidString.lowercased()).jpg")
    }
}
