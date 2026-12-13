import Observation
import UIKit

/// One garment that someone has logged.
struct Item: Identifiable, Hashable {
    let id: UUID
    let batch: UUID
    let mainPhoto: UUID
    /// In the order they were added.
    var extraPhotos: [UUID] = []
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
            id: saved.id, batch: saved.batch, mainPhoto: saved.mainPhoto,
            extraPhotos: saved.extraPhotos, notes: saved.notes, loggedAt: saved.loggedAt,
            position: saved.position)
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
    /// The fetch underway, which anything else that needs one waits for.
    @ObservationIgnored private var loading: Task<Void, Never>?
    /// When photos last asked for new links, so offline they don't ask over and over.
    @ObservationIgnored private var askedForLinks: Date?
    /// Items saved from this phone that AWS hasn't listed yet, so a fetch that started
    /// before they were saved doesn't hide them.
    @ObservationIgnored private var savedHere: [SavedItem] = []
    /// Items edited (as they are now) or deleted (nil) from this phone, and the change's
    /// number, so a fetch that started before the change doesn't undo it.
    @ObservationIgnored private var changedHere: [UUID: (item: SavedItem?, number: Int)] = [:]
    /// How many edits and deletes there have been.
    @ObservationIgnored private var changeCount = 0
    /// Links to each item's photos full size, by item, and when they came from AWS.
    @ObservationIgnored private var fullSizeLinks: [UUID: (links: [UUID: URL], fetchedAt: Date)] = [:]
    /// Items being checked on AWS, so each is only fetched once at a time.
    @ObservationIgnored private var refreshing: [UUID: Task<Refreshed, Never>] = [:]
    /// Photos being downloaded full size, so each is only downloaded once at a time.
    @ObservationIgnored private var downloadingFull: [UUID: Task<UIImage?, Never>] = [:]

    private let copy: PhoneCopy
    private let fullPhotos: FullPhotos
    private let fetchItems: @MainActor () async throws -> [SavedItem]
    private let fetchItem: @MainActor (UUID) async throws -> FetchedItem?
    private let saveItems: SendBatch
    private let editItem: @MainActor (UUID, EditToSave) async throws -> FetchedItem?
    private let deleteItem: @MainActor (UUID) async throws -> Void
    private let downloadPhoto: @MainActor (SavedItem) async throws -> Data
    private let downloadFullPhoto: @MainActor (URL) async throws -> Data
    /// Whether the account this collection belongs to is still signed in.
    private let isSignedIn: @MainActor () -> Bool
    private let now: @MainActor () -> Date

    init(
        copy: PhoneCopy,
        fullPhotos: FullPhotos,
        fetchItems: @escaping @MainActor () async throws -> [SavedItem],
        fetchItem: @escaping @MainActor (UUID) async throws -> FetchedItem?,
        saveItems: @escaping SendBatch,
        editItem: @escaping @MainActor (UUID, EditToSave) async throws -> FetchedItem?,
        deleteItem: @escaping @MainActor (UUID) async throws -> Void,
        downloadPhoto: @escaping @MainActor (SavedItem) async throws -> Data,
        downloadFullPhoto: @escaping @MainActor (URL) async throws -> Data,
        isSignedIn: @escaping @MainActor () -> Bool,
        now: @escaping @MainActor () -> Date = { .now }
    ) {
        self.copy = copy
        self.fullPhotos = fullPhotos
        self.fetchItems = fetchItems
        self.fetchItem = fetchItem
        self.saveItems = saveItems
        self.editItem = editItem
        self.deleteItem = deleteItem
        self.downloadPhoto = downloadPhoto
        self.downloadFullPhoto = downloadFullPhoto
        self.isSignedIn = isSignedIn
        self.now = now
    }

    /// Shows the phone's copy, then quietly checks AWS for changes. Only says it couldn't
    /// load if there's nothing to show. If it's already checking, waits for that.
    func load() async {
        if let loading { return await loading.value }
        let fetching = Task { await fetch() }
        loading = fetching
        await fetching.value
        loading = nil
    }

    private func fetch() async {
        if saved == nil, let kept = copy.items() {
            show(kept)
        } else if state == .failed {
            state = .loading
        }
        do {
            let asked = now()
            let changesBefore = changeCount
            let fetched = try await fetchItems()
            // The copy was wiped meanwhile, and must stay that way.
            guard isSignedIn() else { return }
            let listed = Set(fetched.map(\.id))
            savedHere.removeAll { listed.contains($0.id) }
            let items = withChangesHere(since: changesBefore, to: savedHere + fetched)
            copy.keep(items)
            show(items)
            fetchedAt = asked
        } catch {
            if saved == nil { state = .failed }
        }
    }

    /// Saves a batch and puts its items first. If that fails, none are saved.
    func save(_ batch: BatchToSave, progress: (_ done: Int, _ total: Int) -> Void) async throws {
        let loggedAt = try await saveItems(batch, progress)
        let new = batch.items.enumerated().map { position, item in
            SavedItem(
                id: item.id, batch: batch.id, loggedAt: loggedAt, position: position,
                mainPhoto: item.mainPhoto.id, smallPhoto: nil,
                extraPhotos: item.extraPhotos.map(\.id), notes: item.notes)
        }
        await keepSmallPhotos(of: batch)
        guard isSignedIn() else { return }

        let ids = Set(new.map(\.id))
        savedHere = new + savedHere.filter { !ids.contains($0.id) }
        let hadLoaded = saved != nil
        let all = new + (saved ?? []).filter { !ids.contains($0.id) }
        copy.keep(all)
        show(all)
        // What's on AWS comes with them.
        if !hadLoaded { await load() }
    }

    /// A main photo's small copy. If it isn't on the phone yet, it's downloaded and kept.
    /// Nil if that can't be done right now.
    func photo(of item: Item) async -> UIImage? {
        if let kept = await copy.photo(item.mainPhoto) { return kept }
        // Scrolling fast, a tile is gone again before it's worth downloading its photo.
        try? await Task.sleep(for: .milliseconds(150))
        if Task.isCancelled { return nil }
        if let underway = downloading[item.mainPhoto] { return await underway.value }
        let download = Task { await self.download(item) }
        downloading[item.mainPhoto] = download
        defer { downloading[item.mainPhoto] = nil }
        return await download.value
    }

    private func download(_ item: Item) async -> UIImage? {
        // An older list is fetched again. A list from the phone's copy may be days old.
        // Offline, that's tried once a minute at most.
        let mayAsk = askedForLinks.map { now().timeIntervalSince($0) > 60 } ?? true
        if let loading {
            await loading.value
        } else if haveRunOut(linksFrom: fetchedAt), mayAsk {
            askedForLinks = now()
            await load()
        }
        guard let listed = saved?.first(where: { $0.id == item.id }),
            let jpeg = try? await downloadPhoto(listed),
            // Someone else's photo must never be kept for the next person.
            isSignedIn()
        else { return nil }
        copy.keepPhoto(jpeg, of: item.mainPhoto)
        return await copy.photo(item.mainPhoto)
    }

    // MARK: One item

    /// What checking an item on AWS found.
    enum Refreshed: Equatable {
        /// The collection has it as AWS does now.
        case current
        /// It was deleted on another phone, and is gone from the collection too.
        case deleted
        /// AWS couldn't be reached, so it's left as it was.
        case unreachable
    }

    /// The item as the collection has it now. Nil once it's gone.
    func item(_ id: UUID) -> Item? {
        if case .loaded(let items) = state { items.first { $0.id == id } } else { nil }
    }

    /// Checks AWS for the item, so changes made on another phone show, and one deleted there
    /// goes. Also gets new links to its photos full size. If it's already checking, waits
    /// for that.
    @discardableResult
    func refresh(_ item: Item) async -> Refreshed {
        if let underway = refreshing[item.id] { return await underway.value }
        let checking = Task { await fetchOne(item.id) }
        refreshing[item.id] = checking
        defer { refreshing[item.id] = nil }
        return await checking.value
    }

    private func fetchOne(_ id: UUID) async -> Refreshed {
        // A list already on its way is older than this answer, so it mustn't land after it.
        if let loading { await loading.value }
        let asked = now()
        let changesBefore = changeCount
        let fetched: FetchedItem?
        do { fetched = try await fetchItem(id) } catch { return .unreachable }
        // The copy was wiped meanwhile, and must stay that way.
        guard isSignedIn() else { return .unreachable }
        // Changed from this phone since it was asked for, so this answer is out of date.
        if let change = changedHere[id], change.number > changesBefore {
            return change.item == nil ? .deleted : .current
        }

        guard let fetched else {
            forget(id)
            return .deleted
        }
        fullSizeLinks[id] = (fetched.fullSize, asked)
        // Only if what's shown changed: the small photo's link is new every time.
        if let saved, saved.contains(where: { $0.id == id && Item($0) != Item(fetched.item) }) {
            take(saved.map { $0.id == id ? fetched.item : $0 })
        }
        return .current
    }

    /// What saving an edit did.
    enum Edited: Equatable {
        case saved
        /// It had been deleted on another phone, and is gone from the collection too.
        case deleted
    }

    /// Saves an edit of an item and shows it. If that fails, nothing changes.
    func edit(_ item: Item, to edit: EditToSave) async throws -> Edited {
        let asked = now()
        // Made while it saves, so the new photos show without being downloaded.
        let files = edit.newPhotos.map { ($0.id, $0.file) }
        let copies = Task.detached(priority: .utility) {
            files.compactMap { id, file in
                (try? autoreleasepool { try PhotoCopy.full.jpeg(of: file) }).map { (id, $0) }
            }
        }
        let fetched: FetchedItem?
        do { fetched = try await editItem(item.id, edit) } catch {
            copies.cancel()
            throw error
        }
        // The copy was wiped meanwhile, and must stay that way.
        guard isSignedIn() else { return .saved }
        guard let fetched else {
            forget(item.id)
            return .deleted
        }
        let before = self.item(item.id) ?? item
        changeCount += 1
        changedHere[item.id] = (fetched.item, changeCount)
        fullSizeLinks[item.id] = (fetched.fullSize, asked)
        savedHere = savedHere.map { $0.id == item.id ? fetched.item : $0 }
        if let saved { take(saved.map { $0.id == item.id ? fetched.item : $0 }) }
        fullPhotos.remove(before.extraPhotos.filter { !fetched.item.extraPhotos.contains($0) })
        for (id, jpeg) in await copies.value where isSignedIn() { fullPhotos.keep(jpeg, of: id) }
        return .saved
    }

    /// Deletes an item and all its photos, on AWS and the phone, for good. If that fails,
    /// it's kept.
    func delete(_ item: Item) async throws {
        try await deleteItem(item.id)
        guard isSignedIn() else { return }
        forget(item.id)
    }

    /// Takes an item that's gone from AWS out of the collection, and lets go of its photos.
    private func forget(_ id: UUID) {
        changeCount += 1
        changedHere[id] = (nil, changeCount)
        savedHere.removeAll { $0.id == id }
        fullSizeLinks[id] = nil
        if let saved, let gone = saved.first(where: { $0.id == id }) {
            fullPhotos.remove([gone.mainPhoto] + gone.extraPhotos)
            take(saved.filter { $0.id != id })
        }
    }

    /// The fetched items, with the edits and deletes made from this phone after the fetch
    /// started. Those made before it, AWS has already.
    private func withChangesHere(since number: Int, to fetched: [SavedItem]) -> [SavedItem] {
        changedHere = changedHere.filter { $0.value.number > number }
        return fetched.compactMap { item in
            guard let change = changedHere[item.id] else { return item }
            return change.item
        }
    }

    /// One of an item's photos full size. It's kept where iOS can clear it, so opening the
    /// item again is quick. Nil if it can't be downloaded right now.
    func fullPhoto(_ photo: UUID, of item: Item) async -> UIImage? {
        if let kept = await fullPhotos.photo(photo) { return kept }
        if let underway = downloadingFull[photo] { return await underway.value }
        let download = Task { await downloadFull(photo, of: item) }
        downloadingFull[photo] = download
        defer { downloadingFull[photo] = nil }
        return await download.value
    }

    private func downloadFull(_ photo: UUID, of item: Item) async -> UIImage? {
        if haveRunOut(linksFrom: fullSizeLinks[item.id]?.fetchedAt) { await refresh(item) }
        guard let link = fullSizeLinks[item.id]?.links[photo],
            let jpeg = try? await downloadFullPhoto(link),
            // Someone else's photo must never be kept for the next person.
            isSignedIn()
        else { return nil }
        fullPhotos.keep(jpeg, of: photo)
        return await fullPhotos.photo(photo)
    }

    /// Whether download links fetched then have run out, or nearly. They last an hour.
    private func haveRunOut(linksFrom fetched: Date?) -> Bool {
        fetched.map { now().timeIntervalSince($0) > 55 * 60 } ?? true
    }

    /// Shows these items and keeps them on the phone.
    private func take(_ items: [SavedItem]) {
        copy.keep(items)
        show(items)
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
            if let small, isSignedIn() { copy.keepPhoto(small, of: item.mainPhoto.id) }
        }
    }

    /// The collection on AWS, kept on the phone.
    static func live(session: Session) -> ItemCollection {
        let storage = ItemStorage.live(session: session)
        #if DEBUG
        let save: SendBatch = { batch, progress in
            if StandIns.shared.save == .real {
                return try await storage.save(batch, progress: progress)
            }
            try await StandIns.shared.pretendToSave(batch, progress: progress)
            return .now
        }
        #else
        let save: SendBatch = { try await storage.save($0, progress: $1) }
        #endif
        let account = session.account
        return ItemCollection(
            copy: .live, fullPhotos: .live, fetchItems: storage.items, fetchItem: storage.item,
            saveItems: save, editItem: storage.edit, deleteItem: storage.delete,
            downloadPhoto: storage.smallPhoto,
            downloadFullPhoto: storage.fullPhoto, isSignedIn: { session.account == account })
    }
}

/// Saves a batch, telling `progress` how many of its photos are in. Throws if nothing
/// was saved.
typealias SaveBatch = @MainActor (
    _ batch: BatchToSave, _ progress: (_ done: Int, _ total: Int) -> Void
) async throws -> Void

/// Sends a batch to AWS, the same way, and says when it was first saved there.
typealias SendBatch = @MainActor (
    _ batch: BatchToSave, _ progress: (_ done: Int, _ total: Int) -> Void
) async throws -> Date

/// Something the app can't do yet.
struct NotBuiltYet: Error {}
