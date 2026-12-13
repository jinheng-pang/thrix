import Observation
import UIKit

/// One garment that someone has logged.
struct Item: Identifiable, Hashable {
    let id: UUID
    let batch: UUID
    let mainPhoto: UUID
    var notes = ""
    /// When its batch was first saved.
    let loggedAt: Date
    /// Where it was in its batch, from 0.
    var position = 0
    var isPrettifying = false
}

extension Item {
    init(_ saved: SavedItem) {
        self.init(
            id: saved.id, batch: saved.batch, mainPhoto: saved.mainPhoto, notes: saved.notes,
            loggedAt: saved.loggedAt, position: saved.position)
    }
}

/// All the items in one account, newest first. The phone keeps a copy, so it shows straight
/// away and can be browsed offline.
@MainActor @Observable
final class ItemCollection {
    enum State: Equatable {
        case loading
        case loaded([Item])
        case failed
    }

    private(set) var state = State.loading

    /// What's shown, as AWS and the phone keep it. Nil until there's something to show.
    @ObservationIgnored private var saved: [SavedItem]?
    /// When the list last came from AWS. Its photo links last an hour from then.
    @ObservationIgnored private var fetchedAt: Date?
    /// Photos being downloaded, so each is only downloaded once at a time.
    @ObservationIgnored private var downloading: [UUID: Task<UIImage?, Never>] = [:]
    /// Fetching new photo links, shared by every photo that needs one.
    @ObservationIgnored private var refreshingLinks: Task<Void, Never>?

    private let copy: PhoneCopy
    private let fetchItems: @MainActor () async throws -> [SavedItem]
    private let saveItems: SaveBatch
    private let downloadPhoto: @MainActor (SavedItem) async throws -> Data
    /// Whether the account this collection belongs to is still signed in.
    private let isSignedIn: @MainActor () -> Bool
    private let now: @MainActor () -> Date

    init(
        copy: PhoneCopy,
        fetchItems: @escaping @MainActor () async throws -> [SavedItem],
        saveItems: @escaping SaveBatch,
        downloadPhoto: @escaping @MainActor (SavedItem) async throws -> Data,
        isSignedIn: @escaping @MainActor () -> Bool,
        now: @escaping @MainActor () -> Date = { .now }
    ) {
        self.copy = copy
        self.fetchItems = fetchItems
        self.saveItems = saveItems
        self.downloadPhoto = downloadPhoto
        self.isSignedIn = isSignedIn
        self.now = now
    }

    /// Shows the phone's copy, then quietly checks AWS for changes. Only says it couldn't
    /// load if there's nothing to show.
    func load() async {
        if saved == nil, let kept = copy.items() {
            show(kept)
        } else if state == .failed {
            state = .loading
        }
        do {
            let asked = now()
            let items = try await fetchItems()
            copy.keep(items)
            show(items)
            fetchedAt = asked
        } catch {
            // Leaving the screen cancels loading. That isn't a problem to report.
            if saved == nil, !Task.isCancelled { state = .failed }
        }
    }

    /// Saves a batch and puts its items first. If that fails, none are saved.
    func save(_ batch: BatchToSave, progress: (_ done: Int, _ total: Int) -> Void) async throws {
        try await saveItems(batch, progress)
        let now = Date.now
        let new = batch.items.enumerated().map { position, item in
            SavedItem(
                id: item.id, batch: batch.id, loggedAt: now, position: position,
                mainPhoto: item.mainPhoto.id, smallPhoto: nil,
                extraPhotos: item.extraPhotos.map(\.id), notes: item.notes)
        }
        await keepSmallPhotos(of: batch)

        guard let older = saved else {
            // What's on AWS comes with them.
            show(new)
            await load()
            return
        }
        let ids = Set(new.map(\.id))
        let all = new + older.filter { !ids.contains($0.id) }
        copy.keep(all)
        show(all)
    }

    /// A main photo's small copy. If it isn't on the phone yet, it's downloaded and kept.
    /// Nil if that can't be done right now.
    func photo(of item: Item) async -> UIImage? {
        if let kept = await copy.photo(item.mainPhoto) { return kept }
        if let underway = downloading[item.mainPhoto] { return await underway.value }
        let download = Task { await self.download(item) }
        downloading[item.mainPhoto] = download
        defer { downloading[item.mainPhoto] = nil }
        return await download.value
    }

    private func download(_ item: Item) async -> UIImage? {
        // The links in the list last an hour, so a list that old gets fetched again.
        if let fetchedAt, now().timeIntervalSince(fetchedAt) > 55 * 60 {
            let refreshing = refreshingLinks ?? Task { await load() }
            refreshingLinks = refreshing
            await refreshing.value
            refreshingLinks = nil
        }
        guard let listed = saved?.first(where: { $0.id == item.id }),
            let jpeg = try? await downloadPhoto(listed),
            // Someone else's photo must never be kept for the next person.
            isSignedIn()
        else { return nil }
        copy.keepPhoto(jpeg, of: item.mainPhoto)
        return await copy.photo(item.mainPhoto)
    }

    private func show(_ items: [SavedItem]) {
        saved = items
        let newestFirst = items.sorted {
            ($0.loggedAt, $1.position) > ($1.loggedAt, $0.position)
        }
        state = .loaded(newestFirst.map(Item.init))
    }

    /// So the new items can be seen offline without downloading what was just sent.
    private func keepSmallPhotos(of batch: BatchToSave) async {
        for item in batch.items {
            let file = item.mainPhoto.file
            let small = await Task.detached(priority: .utility) {
                try? autoreleasepool { try PhotoCopy.small.jpeg(of: file) }
            }.value
            if let small { copy.keepPhoto(small, of: item.mainPhoto.id) }
        }
    }

    /// The collection on AWS, kept on the phone.
    static func live(session: Session) -> ItemCollection {
        let storage = ItemStorage.live(session: session)
        #if DEBUG
        let save: SaveBatch = { batch, progress in
            if StandIns.shared.save == .real {
                try await storage.save(batch, progress: progress)
            } else {
                try await StandIns.shared.pretendToSave(batch, progress: progress)
            }
        }
        #else
        let save: SaveBatch = { try await storage.save($0, progress: $1) }
        #endif
        let account = session.account
        return ItemCollection(
            copy: .live, fetchItems: storage.items, saveItems: save,
            downloadPhoto: storage.smallPhoto, isSignedIn: { session.account == account })
    }
}

/// Saves a batch, telling `progress` how many of its photos are in. Throws if nothing
/// was saved.
typealias SaveBatch = @MainActor (
    _ batch: BatchToSave, _ progress: (_ done: Int, _ total: Int) -> Void
) async throws -> Void

/// Something the app can't do yet.
struct NotBuiltYet: Error {}
