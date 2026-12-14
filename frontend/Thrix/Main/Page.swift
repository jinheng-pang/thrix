import Foundation

/// A page pushed over the tabs.
enum Page: Hashable {
    case item(Item)
    /// A haul's page, by the haul's ID, so it shows the haul as it is now.
    case haul(UUID)
}

/// Where the app goes once the item on top has been deleted, and where "Item deleted" shows.
struct AfterDeleting: Equatable {
    let pages: [Page]
    let toast: Toast

    enum Toast: Equatable {
        /// My collection, under the pages.
        case collection
        /// The haul's page the item was opened from, which is still there.
        case haulPage
    }
}

extension [Page] {
    /// Back to the page below the item. A haul page goes too if its last item was deleted,
    /// as then the haul is gone.
    func afterDeleting(hasHaul: (UUID) -> Bool) -> AfterDeleting {
        let below = Array(dropLast())
        if case .haul(let haul)? = below.last, hasHaul(haul) {
            return AfterDeleting(pages: below, toast: .haulPage)
        }
        return AfterDeleting(pages: [], toast: .collection)
    }
}
