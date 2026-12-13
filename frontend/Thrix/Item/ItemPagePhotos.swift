import UIKit

/// An item's photos as its page shows them: the main photo, then its extra photos in
/// the order they were added.
struct ItemPagePhotos {
    struct Photo: Identifiable {
        /// Where it is, from 0 for the main photo.
        let id: Int
        let image: UIImage
        /// What VoiceOver calls it, such as "Extra photo 1 of 2".
        let spokenName: String
    }

    let all: [Photo]

    init(_ item: Item) {
        let extras = item.extraPhotos.count
        all = [Photo(id: 0, image: item.mainPhoto, spokenName: "Main photo")]
            + item.extraPhotos.enumerated().map { index, image in
                Photo(id: index + 1, image: image, spokenName: "Extra photo \(index + 1) of \(extras)")
            }
    }

    /// Dots under the photos say where you are. With one photo there's nowhere else to be.
    var hasDots: Bool { all.count > 1 }
}
