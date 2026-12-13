import UIKit

/// An item's photos as its page shows them: the main photo, then its extra photos in
/// the order they were added, each as far as it has loaded.
struct ItemPagePhotos {
    enum Showing: Equatable {
        /// The best copy so far. For the main photo, its small copy until the full size arrives.
        case photo(UIImage)
        /// A grey tile, until it arrives.
        case loading
        /// A photo that couldn't be downloaded, which can be tried again. The main photo only
        /// says so when it has no small copy to show instead.
        case failed
    }

    struct Photo: Identifiable {
        /// Where it is, from 0 for the main photo.
        let id: Int
        let photoID: UUID
        /// What VoiceOver calls it, such as "Extra photo 1 of 2".
        let spokenName: String
        let showing: Showing
    }

    let all: [Photo]

    /// `loaded` has the best copy of each photo so far, and `failed` the photos that
    /// couldn't be downloaded.
    init(_ item: Item, loaded: [UUID: UIImage] = [:], failed: Set<UUID> = []) {
        let extras = item.extraPhotos.count
        let photos = [(item.mainPhoto, "Main photo")]
            + item.extraPhotos.enumerated().map { ($1, "Extra photo \($0 + 1) of \(extras)") }
        all = photos.enumerated().map { index, photo in
            let (photoID, spokenName) = photo
            let showing: Showing =
                if let image = loaded[photoID] {
                    .photo(image)
                } else if failed.contains(photoID) {
                    .failed
                } else {
                    .loading
                }
            return Photo(id: index, photoID: photoID, spokenName: spokenName, showing: showing)
        }
    }

    /// Dots under the photos say where you are. With one photo there's nowhere else to be.
    var hasDots: Bool { all.count > 1 }
}
