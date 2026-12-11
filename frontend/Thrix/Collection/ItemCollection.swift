import Observation
import UIKit

/// One garment that someone has logged.
struct Item: Identifiable, Hashable {
    let id: UUID
    let mainPhoto: UIImage
    var extraPhotos: [UIImage] = []
    var notes = ""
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
    private let saveItems: ([Item]) async throws -> Void

    init(
        fetchItems: @escaping () async throws -> [Item],
        saveItems: @escaping ([Item]) async throws -> Void
    ) {
        self.fetchItems = fetchItems
        self.saveItems = saveItems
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

    /// Saves new items and puts them first. If that fails, none are saved.
    func save(_ items: [Item]) async throws {
        try await saveItems(items)
        if case .loaded(let older) = state {
            state = .loaded(items + older)
        } else {
            await load()
        }
    }

    /// Stands in until item storage is built (#5). Only development builds can save.
    static var live: ItemCollection {
        #if DEBUG
        let store = StandInItems()
        return ItemCollection(fetchItems: store.fetch, saveItems: store.save)
        #else
        ItemCollection(fetchItems: { [] }, saveItems: { _ in throw NotBuiltYet() })
        #endif
    }
}

/// Something the app can't do yet.
struct NotBuiltYet: Error {}
