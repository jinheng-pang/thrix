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
    /// Opens an item's haul over the item's page, or goes back if the haul's page is the one
    /// under it.
    func openingHaul(_ id: UUID) -> [Page] {
        dropLast().last == .haul(id) ? dropLast() : self + [.haul(id)]
    }

    /// Takes out the page of a haul that went when its last item was moved out of it. That
    /// can leave two pages of the same item in a row, so the one underneath goes too.
    func removing(haul id: UUID) -> [Page] {
        filter { $0 != .haul(id) }.reduce(into: []) { pages, page in
            if case .item(let item) = page, case .item(let below)? = pages.last, below.id == item.id {
                pages.removeLast()
            }
            pages.append(page)
        }
    }

    /// Back to the page below the item. A haul page goes too if its last item was deleted,
    /// as then the haul is gone. So does the item's own page, if it was opened from its
    /// haul's page over that.
    func afterDeleting(hasHaul: (UUID) -> Bool) -> AfterDeleting {
        var below = Array(dropLast())
        if case .item(let deleted)? = last {
            below.removeAll { if case .item(let item) = $0 { item.id == deleted.id } else { false } }
        }
        if case .haul(let haul)? = below.last, hasHaul(haul) {
            return AfterDeleting(pages: below, toast: .haulPage)
        }
        return AfterDeleting(pages: [], toast: .collection)
    }
}
