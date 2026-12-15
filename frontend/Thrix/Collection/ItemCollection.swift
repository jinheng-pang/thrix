import Observation
import UIKit

/// One garment that someone has logged.
struct Item: Identifiable, Hashable {
    let id: UUID
    let batch: UUID
    let haul: UUID
    let mainPhoto: UUID
    /// In the order they were added.
    var extraPhotos: [UUID] = []
    var notes = ""
    /// When its batch was first saved.
    let loggedAt: Date
    /// Where it was in its batch, from 0.
    var position = 0
    var isPrettifying = false
    /// Its haul's name and date. Nil if the phone doesn't have its haul.
    var haulName: String?
    var haulDate: HaulDate?
}

extension Item {
    init(_ saved: SavedItem, in haul: Haul? = nil) {
        self.init(
            id: saved.id, batch: saved.batch, haul: saved.haul, mainPhoto: saved.mainPhoto,
            extraPhotos: saved.extraPhotos, notes: saved.notes, loggedAt: saved.loggedAt,
            position: saved.position, haulName: haul?.name, haulDate: haul?.date)
    }

    /// The day the collection sorts and groups it by: its haul date, or the day it was
    /// logged if the phone doesn't have its haul.
    var day: HaulDate { haulDate ?? HaulDate(loggedAt) }

    /// What VoiceOver says for its tile, such as "Item from Savers Brunswick, Sat 12 Dec".
    func spokenLabel(today: HaulDate) -> String {
        guard let haulName, let haulDate else { return loggedLabel }
        return "Item from \(haulName), \(haulDate.label(today: today))" + prettifying
    }

    /// What VoiceOver says for its tile where its haul is already on the screen, such as
    /// "Item logged December 12, 2026".
    var loggedLabel: String {
        "Item logged \(loggedAt.formatted(date: .long, time: .omitted))" + prettifying
    }

    private var prettifying: String { isPrettifying ? ", prettifying" : "" }
}

/// All the items in one account, newest haul date first. The phone keeps a copy, so it shows straight
/// away and can be browsed offline.
@MainActor @Observable
final class ItemCollection {
    enum State: Equatable {
        case loading
        case loaded([Item])
        case failed
    }

    private(set) var state = State.loading
    /// Every haul that has items in the collection, in no particular order.
    private(set) var hauls: [Haul] = []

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
    /// The same for hauls edited or deleted from this phone.
    @ObservationIgnored private var haulsChangedHere: [UUID: (haul: Haul?, number: Int)] = [:]
    /// How many edits and deletes there have been, of items and hauls.
    @ObservationIgnored private var changeCount = 0
    /// Links to each item's photos full size, by item, and when they came from AWS.
    @ObservationIgnored private var fullSizeLinks: [UUID: (links: [UUID: URL], fetchedAt: Date)] = [:]
    /// Items being checked on AWS, so each is only fetched once at a time.
    @ObservationIgnored private var refreshing: [UUID: Task<Refreshed, Never>] = [:]
    /// Photos being downloaded full size, so each is only downloaded once at a time.
    @ObservationIgnored private var downloadingFull: [UUID: Task<UIImage?, Never>] = [:]

    private let copy: PhoneCopy
    private let fullPhotos: FullPhotos
    private let fetchItems: @MainActor () async throws -> CollectionOnAWS
    private let fetchItem: @MainActor (UUID) async throws -> FetchedItem?
    private let saveItems: SendBatch
    private let editItem: @MainActor (UUID, EditToSave) async throws -> FetchedItem?
    private let deleteItem: @MainActor (UUID) async throws -> Void
    private let saveHaulEdit: @MainActor (UUID, HaulDetails) async throws -> Haul?
    private let deleteHaulOnAWS: @MainActor (UUID) async throws -> Void
    private let downloadPhoto: @MainActor (SavedItem) async throws -> Data
    private let downloadFullPhoto: @MainActor (URL) async throws -> Data
    /// Whether the account this collection belongs to is still signed in.
    private let isSignedIn: @MainActor () -> Bool
    private let now: @MainActor () -> Date

    init(
        copy: PhoneCopy,
        fullPhotos: FullPhotos,
        fetchItems: @escaping @MainActor () async throws -> CollectionOnAWS,
        fetchItem: @escaping @MainActor (UUID) async throws -> FetchedItem?,
        saveItems: @escaping SendBatch,
        editItem: @escaping @MainActor (UUID, EditToSave) async throws -> FetchedItem?,
        deleteItem: @escaping @MainActor (UUID) async throws -> Void,
        editHaul: @escaping @MainActor (UUID, HaulDetails) async throws -> Haul?,
        deleteHaul: @escaping @MainActor (UUID) async throws -> Void,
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
        saveHaulEdit = editHaul
        deleteHaulOnAWS = deleteHaul
        self.downloadPhoto = downloadPhoto
        self.downloadFullPhoto = downloadFullPhoto
        self.isSignedIn = isSignedIn
        self.now = now
    }

    /// Shows the phone's copy, then quietly checks AWS for changes. Only says it couldn't
    /// load if there's nothing to show. If it's already checking, waits for that.
    func load() async {
        if let loading { return await loading.value }
        let fetching = Task {
            await fetch()
            // Before anything waiting for it goes on, so that can start another.
            loading = nil
        }
        loading = fetching
        await fetching.value
    }

    private func fetch() async {
        if saved == nil, let kept = copy.collection() {
            show(kept.items, knowing: kept.hauls)
        } else if state == .failed {
            state = .loading
        }
        do {
            let asked = now()
            let changesBefore = changeCount
            let fetched = try await fetchItems()
            // The copy was wiped meanwhile, and must stay that way.
            guard isSignedIn() else { return }
            let listed = Set(fetched.items.map(\.id))
            savedHere.removeAll { listed.contains($0.id) }
            let items = withChangesHere(since: changesBefore, to: savedHere + fetched.items)
            take(items, knowing: haulsChangedHere.values.compactMap(\.haul) + fetched.hauls)
            fetchedAt = asked
        } catch {
            if saved == nil { state = .failed }
        }
    }

    /// Saves a batch and puts its items in their haul date's place. If that fails, none are saved.
    func save(_ batch: BatchToSave, progress: (_ done: Int, _ total: Int) -> Void) async throws {
        let result: BatchSaved
        do {
            result = try await saveItems(batch, progress)
        } catch ItemStorage.Refusal.haulRemoved {
            // So it's gone from the haul sheet too.
            loadAfresh()
            throw ItemStorage.Refusal.haulRemoved
        }
        let new = batch.items.enumerated().map { position, item in
            SavedItem(
                id: item.id, batch: batch.id, haul: result.itemHauls[item.id] ?? result.haul.id,
                loggedAt: result.loggedAt, position: position,
                mainPhoto: item.mainPhoto.id, smallPhoto: nil,
                extraPhotos: item.extraPhotos.map(\.id), notes: item.notes)
        }
        await keepSmallPhotos(of: batch)
        guard isSignedIn() else { return }

        let ids = Set(new.map(\.id))
        savedHere = new + savedHere.filter { !ids.contains($0.id) }
        let hadLoaded = saved != nil
        let all = new + (saved ?? []).filter { !ids.contains($0.id) }
        take(all, knowing: [result.haul])
        // What's on AWS comes with them.
        if !hadLoaded { await load() }
        // Moved since an earlier try, to a haul this phone hasn't heard of.
        if new.contains(where: { haul($0.haul) == nil }) { loadAfresh() }
    }

    // MARK: Hauls

    /// Every haul, newest haul date first. Of two on the same day, the one that got the
    /// latest batch comes first.
    var recentHauls: [RecentHaul] {
        var first: [UUID: [Item]] = [:]
        for item in items where first[item.haul, default: []].count < RecentHaul.shownCount {
            first[item.haul, default: []].append(item)
        }
        return hauls.map { RecentHaul(haul: $0, firstItems: first[$0.id] ?? []) }.sorted {
            ($0.haul.date, $0.newest?.loggedAt ?? .distantPast)
                > ($1.haul.date, $1.newest?.loggedAt ?? .distantPast)
        }
    }

    /// Every place a haul is from, most recently used first, by the order of `recentHauls`.
    /// The phone has the whole collection, so a place goes with its last haul.
    var places: [YourPlace] {
        var order: [Place] = []
        var counts: [UUID: Int] = [:]
        for case let place? in recentHauls.map(\.haul.place) {
            if counts[place.id] == nil { order.append(place) }
            counts[place.id, default: 0] += 1
        }
        return order.map { YourPlace(place: $0, haulCount: counts[$0.id] ?? 0) }
    }

    /// One haul as the collection has it now. Nil once it's gone, which it is with its last
    /// item.
    func haul(_ id: UUID) -> Haul? {
        hauls.first { $0.id == id }
    }

    /// The same, with the photos that stand for it on its card.
    func recentHaul(_ id: UUID) -> RecentHaul? {
        haul(id).map { RecentHaul(haul: $0, firstItems: Array(items(in: id).prefix(RecentHaul.shownCount))) }
    }

    /// One haul's items, in the collection's order.
    func items(in haulID: UUID) -> [Item] {
        items.filter { $0.haul == haulID }
    }

    /// The day it is where the phone is, which haul dates are shown against.
    var today: HaulDate { HaulDate(now()) }

    /// Such as "64 items · 18 hauls". Nil until there's a collection to show.
    var counts: String? {
        guard isLoaded else { return nil }
        return "\(counted(items.count, "item")) · \(counted(hauls.count, "haul"))"
    }

    /// Whether there's a collection to show, from the phone's copy or AWS.
    var isLoaded: Bool {
        if case .loaded = state { true } else { false }
    }

    /// The haul a new batch starts in: the one that got the latest batch, if that was
    /// saved today, as the phone sees it.
    var startingHaul: Haul? {
        guard let latest = items.max(by: { $0.loggedAt < $1.loggedAt }),
            HaulDate(latest.loggedAt) == HaulDate(now())
        else { return nil }
        return hauls.first { $0.id == latest.haul }
    }

    /// Saves an edit of a haul and shows it. If that fails, nothing changes.
    func editHaul(_ haul: Haul, to details: HaulDetails) async throws -> Edited {
        let edited = try await saveHaulEdit(haul.id, details)
        // The copy was wiped meanwhile, and must stay that way.
        guard isSignedIn() else { return .saved }
        guard let edited else {
            forgetHaul(haul.id)
            return .deleted
        }
        changeCount += 1
        haulsChangedHere[haul.id] = (edited, changeCount)
        if let saved { take(saved, knowing: [edited]) }
        return .saved
    }

    /// Deletes a haul and all its items and their photos, on AWS and the phone, for good. If
    /// that fails, some of its items may be gone, and the rest are kept.
    func deleteHaul(_ haul: Haul) async throws {
        do {
            try await deleteHaulOnAWS(haul.id)
        } catch {
            loadAfresh()
            throw error
        }
        guard isSignedIn() else { return }
        forgetHaul(haul.id)
    }

    /// Takes a haul that's gone from AWS out of the collection, with all its items. Any that
    /// another phone had moved to a different haul come back with the list.
    private func forgetHaul(_ id: UUID) {
        forget(Set((savedHere + (saved ?? [])).filter { $0.haul == id }.map(\.id)))
        haulsChangedHere[id] = (nil, changeCount)
        loadAfresh()
    }

    /// Quietly gets the whole list, from after now: one already on its way is older.
    private func loadAfresh() {
        Task {
            if let loading { await loading.value }
            await load()
        }
    }

    /// What's shown: newest haul date first, then newest logged, then in the order picked.
    private var items: [Item] {
        if case .loaded(let items) = state { items } else { [] }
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
            forget([id])
            return .deleted
        }
        fullSizeLinks[id] = (fetched.fullSize, asked)
        // Only if what's shown changed: the small photo's link is new every time.
        if let saved, saved.contains(where: { $0.id == id && Item($0) != Item(fetched.item) }) {
            take(saved.map { $0.id == id ? fetched.item : $0 })
            // Moved on another phone to a haul this one hasn't heard of.
            if haul(fetched.item.haul) == nil { loadAfresh() }
        }
        return .current
    }

    /// What saving an edit did.
    enum Edited: Equatable {
        case saved
        /// It had been deleted on another phone, and is gone from the collection too.
        case deleted
    }

    /// Saves an edit of an item and shows it, in its new haul if it moved. If that fails,
    /// nothing changes.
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
            // So the haul it was moving to is gone from the haul sheet too.
            if case ItemStorage.Refusal.haulRemoved = error { loadAfresh() }
            throw error
        }
        // The copy was wiped meanwhile, and must stay that way.
        guard isSignedIn() else { return .saved }
        guard let fetched else {
            forget([item.id])
            return .deleted
        }
        let before = self.item(item.id) ?? item
        changeCount += 1
        changedHere[item.id] = (fetched.item, changeCount)
        fullSizeLinks[item.id] = (fetched.fullSize, asked)
        savedHere = savedHere.map { $0.id == item.id ? fetched.item : $0 }
        if let saved {
            take(saved.map { $0.id == item.id ? fetched.item : $0 }, knowing: [fetched.haul].compactMap(\.self))
        }
        fullPhotos.remove(before.extraPhotos.filter { !fetched.item.extraPhotos.contains($0) })
        for (id, jpeg) in await copies.value where isSignedIn() { fullPhotos.keep(jpeg, of: id) }
        return .saved
    }

    /// Deletes an item and all its photos, on AWS and the phone, for good. If that fails,
    /// it's kept.
    func delete(_ item: Item) async throws {
        try await deleteItem(item.id)
        guard isSignedIn() else { return }
        forget([item.id])
    }

    /// Takes items that are gone from AWS out of the collection, and lets go of their photos.
    private func forget(_ ids: Set<UUID>) {
        changeCount += 1
        for id in ids {
            changedHere[id] = (nil, changeCount)
            fullSizeLinks[id] = nil
        }
        savedHere.removeAll { ids.contains($0.id) }
        guard let saved else { return }
        let gone = saved.filter { ids.contains($0.id) }
        guard !gone.isEmpty else { return }
        fullPhotos.remove(gone.flatMap { [$0.mainPhoto] + $0.extraPhotos })
        take(saved.filter { !ids.contains($0.id) })
    }

    /// The fetched items, with the edits and deletes made from this phone after the fetch
    /// started. Those made before it, AWS has already. A haul deleted here takes items this
    /// phone never saw with it.
    private func withChangesHere(since number: Int, to fetched: [SavedItem]) -> [SavedItem] {
        changedHere = changedHere.filter { $0.value.number > number }
        haulsChangedHere = haulsChangedHere.filter { $0.value.number > number }
        return fetched.compactMap { item in
            if let change = haulsChangedHere[item.haul], change.haul == nil { return nil }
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

    /// Shows these items and keeps them on the phone, with their hauls as `known` has them,
    /// or as they were.
    private func take(_ items: [SavedItem], knowing known: [Haul] = []) {
        show(items, knowing: known)
        copy.keep(items, hauls: hauls)
    }

    private func show(_ items: [SavedItem], knowing known: [Haul]) {
        saved = items
        hauls = Self.hauls(of: items, knowing: known + hauls)
        let byID = Dictionary(uniqueKeysWithValues: hauls.map { ($0.id, $0) })
        let shown = items.map { Item($0, in: byID[$0.haul]) }
        state = .loaded(shown.sorted {
            ($0.day, $0.loggedAt, $1.position) > ($1.day, $1.loggedAt, $0.position)
        })
    }

    /// The hauls these items are in, as the first of `known` to have each. Each counts the
    /// items it has here: the phone has the whole collection, so a haul goes with its last
    /// item, whether that was deleted here or on another phone.
    private static func hauls(of items: [SavedItem], knowing known: [Haul]) -> [Haul] {
        let counts = Dictionary(grouping: items, by: \.haul).mapValues(\.count)
        var seen = Set<UUID>()
        return known.compactMap { haul in
            guard let count = counts[haul.id], seen.insert(haul.id).inserted else { return nil }
            return haul.with(itemCount: count)
        }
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
            let haul = batch.haul.haul
            return BatchSaved(loggedAt: .now, haul: haul.with(itemCount: haul.itemCount + batch.items.count))
        }
        #else
        let save: SendBatch = { try await storage.save($0, progress: $1) }
        #endif
        let account = session.account
        return ItemCollection(
            copy: .live, fullPhotos: .live, fetchItems: storage.collection, fetchItem: storage.item,
            saveItems: save, editItem: storage.edit, deleteItem: storage.delete,
            editHaul: storage.editHaul, deleteHaul: storage.deleteHaul,
            downloadPhoto: storage.smallPhoto,
            downloadFullPhoto: storage.fullPhoto, isSignedIn: { session.account == account })
    }
}

/// A haul as the haul sheet and the Hauls view list it, with the photos that stand for it.
struct RecentHaul: Identifiable, Equatable {
    let haul: Haul
    /// Its first items in the collection's order, up to `shownCount`, whose photos stand
    /// for it.
    let firstItems: [Item]

    /// How many of its items' photos a haul card shows.
    static let shownCount = 3

    var id: UUID { haul.id }

    /// The item it got last: all its items have the same haul date, so they're in the
    /// order they were logged.
    var newest: Item? { firstItems.first }

    /// The photos its card shows when zoomed in.
    var mosaic: HaulMosaic {
        HaulMosaic(items: firstItems, more: max(0, haul.itemCount - firstItems.count))
    }

    /// What VoiceOver says for its card at this size, such as "Savers Brunswick, Brunswick,
    /// Sat 12 Dec, 3 items", and "prettifying" if any photo the card shows is.
    func spokenLabel(today: HaulDate, zoom: HaulZoom) -> String {
        let shown = zoom.shownItems(of: self)
        let parts = [
            haul.name, haul.area, haul.date.label(today: today), counted(haul.itemCount, "item"),
            shown.contains(where: \.isPrettifying) ? "prettifying" : nil,
        ]
        return parts.compactMap(\.self).joined(separator: ", ")
    }
}

/// A haul's photos on its card in the Hauls view, zoomed in: 1 fills it, 2 sit side by side,
/// and 3 show one big photo on the left with two stacked beside it.
struct HaulMosaic: Equatable {
    /// Its first items, in the collection's order.
    let items: [Item]
    /// How many of its items aren't shown, as "+N" over the third photo. 0 for none.
    let more: Int
}

/// One of the account's places, with how many hauls are from it.
struct YourPlace: Equatable, Identifiable, Sendable {
    let place: Place
    let haulCount: Int

    var id: UUID { place.id }
}

/// Saves a batch, telling `progress` how many of its photos are in. Throws if nothing
/// was saved.
typealias SaveBatch = @MainActor (
    _ batch: BatchToSave, _ progress: (_ done: Int, _ total: Int) -> Void
) async throws -> Void

/// Sends a batch to AWS, the same way, and says when it was first saved there and the
/// haul it's in.
typealias SendBatch = @MainActor (
    _ batch: BatchToSave, _ progress: (_ done: Int, _ total: Int) -> Void
) async throws -> BatchSaved

/// Something the app can't do yet.
struct NotBuiltYet: Error {}
