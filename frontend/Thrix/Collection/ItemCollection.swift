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
    private let saveItems: SaveBatch

    init(
        fetchItems: @escaping () async throws -> [Item],
        saveItems: @escaping SaveBatch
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

    /// Saves a batch and puts its items first. If that fails, none are saved.
    func save(
        _ batch: BatchToSave, _ items: [Item], progress: (_ done: Int, _ total: Int) -> Void
    ) async throws {
        try await saveItems(batch, items, progress)
        if case .loaded(let older) = state {
            state = .loaded(items + older)
        } else {
            await load()
        }
    }

    /// Items saved on AWS. Until the collection is fetched from there too, it shows only
    /// what's been saved since the app opened, and in development, made-up samples.
    static func live(session: Session) -> ItemCollection {
        let storage = ItemStorage.live(session: session)
        #if DEBUG
        let store = StandInItems(storage: storage)
        return ItemCollection(fetchItems: store.fetch, saveItems: store.save)
        #else
        return ItemCollection(fetchItems: { [] }) { batch, _, progress in
            try await storage.save(batch, progress: progress)
        }
        #endif
    }
}

/// Saves a batch, shown in the collection as `items`, telling `progress` how many of its
/// photos are in. Throws if nothing was saved.
typealias SaveBatch = @MainActor (
    _ batch: BatchToSave, _ items: [Item], _ progress: (_ done: Int, _ total: Int) -> Void
) async throws -> Void

/// Something the app can't do yet.
struct NotBuiltYet: Error {}
