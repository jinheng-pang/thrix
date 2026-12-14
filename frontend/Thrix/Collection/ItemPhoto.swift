import SwiftUI

/// An item's main photo, blank until it's on the phone.
struct ItemPhoto: View {
    let item: Item?
    let photo: (Item) async -> UIImage?

    @State private var image: UIImage?

    var body: some View {
        PhotoOrBlank(image: image)
            .task(id: item?.mainPhoto) {
                image = nil
                if let item { image = await photo(item) }
            }
    }
}
