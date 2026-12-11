import Observation
import UIKit

/// One garment that someone has logged.
struct Item: Identifiable, Hashable {
    let id: UUID
    let mainPhoto: UIImage
    let loggedAt: Date
    var isPrettifying = false
}

/// All the items in one account, newest first.
@MainActor @Observable
final class ItemCollection {
    enum State: Equatable {
        case loading
        case loaded([Item])
        case failed
    }

    private(set) var state = State.loading

    private let fetchItems: () async throws -> [Item]

    init(fetchItems: @escaping () async throws -> [Item]) {
        self.fetchItems = fetchItems
    }

    /// Gets the items. If that fails, any we already have stay on screen.
    func load() async {
        if state == .failed { state = .loading }
        do {
            let items = try await fetchItems()
            state = .loaded(items.sorted { $0.loggedAt > $1.loggedAt })
        } catch {
            // Leaving the screen cancels loading. That isn't a problem to report.
            if state == .loading, !Task.isCancelled { state = .failed }
        }
    }

    /// Stands in until the item backend is built: samples while developing, otherwise nothing.
    static var live: ItemCollection {
        #if DEBUG
        ItemCollection { SampleItems.all }
        #else
        ItemCollection { [] }
        #endif
    }
}
