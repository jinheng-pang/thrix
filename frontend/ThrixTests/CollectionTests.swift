import Foundation
import Testing
import UIKit
@testable import Thrix

@MainActor
struct CollectionTests {
    /// Where the phone keeps its copy of the collection.
    private let folder: URL
    /// Where it keeps photos full size, which iOS can clear.
    private let cache: URL
    private let store = FakeItemStore()
    /// What the phone's clock says.
    private let clock = Clock()

    init() throws {
        // Named like the phone's "Application Support", as a space in the path once hid
        // every photo.
        folder = FileManager.default.temporaryDirectory
            .appending(path: "Application Support \(UUID().uuidString)")
        cache = FileManager.default.temporaryDirectory.appending(path: "Full Photos \(UUID().uuidString)")
    }

    /// Opening the collection, as when the app opens.
    private func open() -> ItemCollection {
        ItemCollection(
            copy: PhoneCopy(folder: folder), fullPhotos: FullPhotos(folder: cache),
            fetchItems: store.fetch, fetchItem: store.fetchOne, saveItems: store.save,
            editItem: store.edit, deleteItem: store.delete,
            editHaul: store.editHaul, deleteHaul: store.deleteHaul,
            downloadPhoto: store.download, downloadFullPhoto: store.downloadFull,
            isSignedIn: { [store] in store.isSignedIn }, now: { [clock] in clock.now })
    }

    private func saved(
        daysAgo: Double, batch: UUID = UUID(), position: Int = 0, haul: Haul = FakeItemStore.market
    ) -> SavedItem {
        SavedItem(
            id: UUID(), batch: batch, haul: haul.id, loggedAt: Date(timeIntervalSince1970: 1_797_000_000 - daysAgo * 86400),
            position: position, mainPhoto: UUID(), smallPhoto: nil, extraPhotos: [], notes: "")
    }

    private func ids(_ collection: ItemCollection) -> [UUID]? {
        if case .loaded(let items) = collection.state { items.map(\.id) } else { nil }
    }

    @Test func showsNewestFirstInTheOrderTheyWerePicked() async {
        let batch = UUID()
        let old = saved(daysAgo: 9)
        let second = saved(daysAgo: 1, batch: batch, position: 1)
        let first = saved(daysAgo: 1, batch: batch, position: 0)
        store.items = [old, second, first]
        let collection = open()
        #expect(collection.state == .loading)

        await collection.load()

        #expect(ids(collection) == [first.id, second.id, old.id])
    }

    @Test func showsTheNewestHaulDateFirstThenTheNewestLogged() async {
        // Logged yesterday, but got last week.
        let lastWeek = haul("Vinted", day: 6)
        store.hauls.append(lastWeek)
        let batch = UUID()
        let gotLastWeek = saved(daysAgo: 1, haul: lastWeek)
        let gotSunday = saved(daysAgo: 5)
        let gotSundayLoggedLater = saved(daysAgo: 2, batch: batch, position: 1)
        let gotSundayFirstPicked = saved(daysAgo: 2, batch: batch, position: 0)
        store.items = [gotLastWeek, gotSunday, gotSundayLoggedLater, gotSundayFirstPicked]
        let collection = open()

        await collection.load()

        #expect(ids(collection) == [gotSundayFirstPicked.id, gotSundayLoggedLater.id, gotSunday.id, gotLastWeek.id])
        // Its month heading goes by the day it was got, too.
        #expect(collection.state.items.last?.day == HaulDate(year: 2026, month: 12, day: 6))
    }

    @Test func aHaulGotLastMonthIsUnderLastMonthsHeading() async {
        let november = Haul(
            id: UUID(), name: "Salvos Northcote", date: HaulDate(year: 2026, month: 11, day: 30), itemCount: 1)
        store.hauls.append(november)
        // Logged in December.
        store.items = [saved(daysAgo: 1, haul: november)]
        let collection = open()

        await collection.load()

        #expect(collection.state.items.map { HaulMonth(containing: $0.day).title } == ["November 2026"])
    }

    @Test func showsThePhonesCopyStraightAway() async throws {
        let kept = saved(daysAgo: 1)
        store.items = [kept]
        await open().load()
        store.isSlow = true
        let collection = open()

        let loading = Task { await collection.load() }
        for _ in 0..<10 { await Task.yield() }

        #expect(ids(collection) == [kept.id])
        loading.cancel()
    }

    @Test func thenShowsWhatChangedOnAWS() async {
        let old = saved(daysAgo: 9), new = saved(daysAgo: 1)
        store.items = [old]
        await open().load()
        store.items = [old, new]

        let collection = open()
        await collection.load()

        #expect(ids(collection) == [new.id, old.id])
        // And it's kept for next time.
        store.isOffline = true
        let nextTime = open()
        await nextTime.load()
        #expect(ids(nextTime) == [new.id, old.id])
    }

    @Test func keepsTheCopyQuietlyWhenAWSCantBeReached() async {
        let kept = saved(daysAgo: 1)
        store.items = [kept]
        await open().load()
        store.isOffline = true

        let collection = open()
        await collection.load()

        #expect(ids(collection) == [kept.id])
    }

    @Test func onlyFailsWhenThePhoneHasNoCopy() async {
        store.isOffline = true
        let collection = open()
        await collection.load()
        #expect(collection.state == .failed)

        store.isOffline = false
        await collection.load()
        #expect(collection.state == .loaded([]))
    }

    @Test func anEmptyCollectionIsKeptTooIsACopyToo() async {
        await open().load()
        store.isOffline = true

        let collection = open()
        await collection.load()

        #expect(collection.state == .loaded([]))
    }

    // MARK: Saving

    private func batch(_ count: Int, into haul: ChosenHaul = .new(named: "Vinted")) throws -> BatchToSave {
        BatchToSave(id: UUID(), haul: haul, items: try (0..<count).map { index in
            .init(
                id: UUID(),
                mainPhoto: .init(id: UUID(), file: try TestPhotos.file(width: 300, height: 400)),
                extraPhotos: [], notes: "Item \(index)")
        })
    }

    @Test func savedItemsComeFirstInTheOrderTheyWerePicked() async throws {
        let old = saved(daysAgo: 1)
        store.items = [old]
        let collection = open()
        await collection.load()
        let new = try batch(2)

        try await collection.save(new) { _, _ in }

        #expect(ids(collection) == new.items.map(\.id) + [old.id])
        guard case .loaded(let items) = collection.state else { return }
        #expect(items.prefix(2).map(\.notes) == ["Item 0", "Item 1"])
    }

    @Test func savedItemsGoInTheirHaulDatesPlace() async throws {
        let lastWeek = haul("Vinted", day: 6)
        store.hauls.append(lastWeek)
        let gotLastWeek = saved(daysAgo: 3, haul: lastWeek)
        let gotSunday = saved(daysAgo: 1)
        store.items = [gotLastWeek, gotSunday]
        let collection = open()
        await collection.load()
        let new = try batch(1, into: .saved(lastWeek))

        try await collection.save(new) { _, _ in }

        #expect(ids(collection) == [gotSunday.id, new.items[0].id, gotLastWeek.id])
    }

    @Test func savedItemsTakeTheDateAWSGaveThem() async throws {
        let old = saved(daysAgo: 1)
        store.items = [old]
        let collection = open()
        await collection.load()

        try await collection.save(try batch(1)) { _, _ in }

        guard case .loaded(let items) = collection.state else { return }
        #expect(items[0].loggedAt == old.loggedAt.addingTimeInterval(3600))
    }

    @Test func savedItemsAreThereOfflineNextTime() async throws {
        let collection = open()
        await collection.load()
        let new = try batch(1)
        try await collection.save(new) { _, _ in }
        store.isOffline = true

        let nextTime = open()
        await nextTime.load()

        #expect(ids(nextTime) == new.items.map(\.id))
        guard case .loaded(let items) = nextTime.state else { return }
        #expect(await nextTime.photo(of: items[0]) != nil)
    }

    @Test func savedItemsShowEvenIfTheCollectionHadntLoaded() async throws {
        let old = saved(daysAgo: 1)
        store.items = [old]
        store.isOffline = true
        let collection = open()
        await collection.load()
        #expect(collection.state == .failed)
        store.isOffline = false
        let new = try batch(1)

        try await collection.save(new) { _, _ in }

        #expect(ids(collection) == new.items.map(\.id) + [old.id])
    }

    @Test func nothingIsAddedWhenSavingFails() async throws {
        let old = saved(daysAgo: 1)
        store.items = [old]
        let collection = open()
        await collection.load()
        store.isOffline = true

        await #expect(throws: URLError.self) { try await collection.save(try batch(1)) { _, _ in } }

        #expect(ids(collection) == [old.id])
    }

    // MARK: Hauls

    private func haul(_ name: String, day: Int) -> Haul {
        Haul(id: UUID(), name: name, date: HaulDate(year: 2026, month: 12, day: day), itemCount: 1)
    }

    @Test func haulsComeWithTheItemsCounted() async {
        store.items = [saved(daysAgo: 2), saved(daysAgo: 1)]
        let collection = open()

        await collection.load()

        #expect(collection.hauls == [FakeItemStore.market.counting(2)])
    }

    @Test func countsItemsAndHaulsWithSingulars() async throws {
        let vinted = haul("Vinted", day: 10)
        store.hauls.append(vinted)
        let onlyInVinted = saved(daysAgo: 2, haul: vinted)
        // Its haul is missing, so it's counted as an item but in no haul.
        store.items = [saved(daysAgo: 1), saved(daysAgo: 3), onlyInVinted, saved(daysAgo: 4, haul: haul("Gone", day: 1))]
        let collection = open()
        #expect(collection.counts == nil)
        await collection.load()
        #expect(collection.counts == "4 items · 2 hauls")

        try await collection.delete(Item(onlyInVinted))
        #expect(collection.counts == "3 items · 1 haul")
        #expect(collection.recentHauls.map(\.haul.name) == ["Camberwell Sunday Market"])

        for item in collection.state.items.dropFirst() { try await collection.delete(item) }
        #expect(collection.counts == "1 item · 1 haul")
    }

    @Test func keepsHaulsOnThePhone() async {
        store.items = [saved(daysAgo: 1)]
        await open().load()
        store.isOffline = true

        let collection = open()
        await collection.load()

        #expect(collection.hauls == [FakeItemStore.market])
    }

    @Test func throwsAwayACopyFromBeforeHauls() async throws {
        // As the version before hauls kept it: items without a haul, and no hauls file.
        let old = #"[{"id":"\#(UUID())","batch":"\#(UUID())","loggedAt":800000000,"position":0,"#
            + #""mainPhoto":"\#(UUID())","extraPhotos":[],"notes":""}]"#
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(old.utf8).write(to: folder.appending(path: "items.json"))
        store.isOffline = true
        let collection = open()

        await collection.load()
        #expect(collection.state == .failed)

        let new = saved(daysAgo: 1)
        store.items = [new]
        store.isOffline = false
        await collection.load()
        #expect(ids(collection) == [new.id])
    }

    @Test func aSavedBatchsHaulComesFromAWS() async throws {
        store.items = [saved(daysAgo: 1)]
        let collection = open()
        await collection.load()
        let new = ChosenHaul.new(named: "Vinted")

        try await collection.save(try batch(2, into: new)) { _, _ in }

        #expect(Set(collection.hauls) == [FakeItemStore.market, new.haul.counting(2)])
        store.isOffline = true
        let nextTime = open()
        await nextTime.load()
        #expect(Set(nextTime.hauls) == Set(collection.hauls))
    }

    @Test func aHaulCountsOneLessForADeletedItemAndGoesWithItsLast() async throws {
        let vinted = haul("Vinted", day: 10)
        store.hauls.append(vinted)
        store.items = [saved(daysAgo: 1), saved(daysAgo: 2, haul: vinted), saved(daysAgo: 3, haul: vinted)]
        let collection = open()
        await collection.load()
        let inVinted = { collection.state.items.filter { $0.haul == vinted.id } }

        try await collection.delete(inVinted()[0])
        #expect(collection.hauls.first { $0.id == vinted.id }?.itemCount == 1)

        try await collection.delete(inVinted()[0])
        #expect(collection.hauls == [FakeItemStore.market])
    }

    @Test func aHaulsItemsComeInTheItemsOrder() async throws {
        let vinted = haul("Vinted", day: 10)
        store.hauls.append(vinted)
        let batch = UUID()
        let older = saved(daysAgo: 3, haul: vinted)
        let secondPicked = saved(daysAgo: 1, batch: batch, position: 1, haul: vinted)
        let firstPicked = saved(daysAgo: 1, batch: batch, position: 0, haul: vinted)
        store.items = [older, saved(daysAgo: 2), secondPicked, firstPicked]
        let collection = open()
        await collection.load()

        #expect(collection.haul(vinted.id) == vinted.counting(3))
        #expect(collection.items(in: vinted.id).map(\.id) == [firstPicked.id, secondPicked.id, older.id])
    }

    @Test func aHaulGoneOnAnotherPhoneIsNoLongerThere() async throws {
        let vinted = haul("Vinted", day: 10)
        store.hauls.append(vinted)
        store.items = [saved(daysAgo: 1), saved(daysAgo: 2, haul: vinted)]
        let collection = open()
        await collection.load()

        store.items.removeAll { $0.haul == vinted.id }
        await collection.load()

        #expect(collection.haul(vinted.id) == nil)
        #expect(collection.items(in: vinted.id).isEmpty)
    }

    @Test func aRemovedHaulGoesWhenSavingFindsIt() async throws {
        let vinted = haul("Vinted", day: 10)
        store.hauls.append(vinted)
        store.items = [saved(daysAgo: 1), saved(daysAgo: 2, haul: vinted)]
        let collection = open()
        await collection.load()
        // Its last item is deleted on another phone.
        store.items.removeAll { $0.haul == vinted.id }

        await #expect(throws: ItemStorage.Refusal.haulRemoved) {
            try await collection.save(try batch(1, into: .saved(vinted))) { _, _ in }
        }
        await collection.load()

        #expect(collection.hauls == [FakeItemStore.market])
    }

    @Test func anItemWhoseHaulIsMissingGoesByItsDateLoggedAndIsInNoHaul() async throws {
        let lastWeek = haul("Vinted", day: 6)
        store.hauls.append(lastWeek)
        let gotSunday = saved(daysAgo: 4)
        let gotLastWeek = saved(daysAgo: 1, haul: lastWeek)
        // Logged on 9 or 10 December, wherever the phone is: between the two hauls.
        let noHaul = saved(daysAgo: 2, haul: haul("Gone", day: 1))
        store.items = [gotSunday, gotLastWeek, noHaul]
        let collection = open()

        await collection.load()

        #expect(ids(collection) == [gotSunday.id, noHaul.id, gotLastWeek.id])
        #expect(collection.recentHauls.map(\.haul.name) == ["Camberwell Sunday Market", "Vinted"])
        let shown = try #require(collection.state.items.first { $0.id == noHaul.id })
        #expect(shown.haulName == nil)
    }

    @Test func startsOnTheHaulOfTodaysLatestBatch() async {
        let vinted = haul("Vinted", day: 10)
        store.hauls.append(vinted)
        store.items = [saved(daysAgo: 0.01, haul: vinted), saved(daysAgo: 0)]
        let collection = open()
        await collection.load()

        #expect(collection.startingHaul == FakeItemStore.market)
    }

    @Test func startsOnTheHaulOfTodaysLatestBatchEvenIfItsHaulIsOlder() async {
        let lastWeek = haul("Vinted", day: 6)
        store.hauls.append(lastWeek)
        store.items = [saved(daysAgo: 0.01), saved(daysAgo: 0, haul: lastWeek)]
        let collection = open()
        await collection.load()

        #expect(collection.startingHaul?.id == lastWeek.id)
    }

    @Test func startsOnNoHaulIfNothingWasSavedToday() async {
        store.items = [saved(daysAgo: 1)]
        let collection = open()
        await collection.load()

        #expect(collection.startingHaul == nil)
    }

    @Test func listsHaulsNewestDateFirstThenNewestBatch() async {
        let older = haul("Vinted", day: 10)
        let sameDayEarlier = haul("Savers", day: 13)
        let sameDayLater = haul("Salvos", day: 13)
        store.hauls = [older, sameDayEarlier, sameDayLater]
        let newest = saved(daysAgo: 1, haul: sameDayLater)
        store.items = [
            saved(daysAgo: 0, haul: older), saved(daysAgo: 3, haul: sameDayLater), newest,
            saved(daysAgo: 2, haul: sameDayEarlier),
        ]
        let collection = open()
        await collection.load()

        let recent = collection.recentHauls
        #expect(recent.map(\.haul.name) == ["Salvos", "Savers", "Vinted"])
        // Each shows its newest item.
        #expect(recent[0].newest?.id == newest.id)
    }

    // MARK: Places

    private func haul(at place: Place, day: Int) -> Haul {
        Haul(id: UUID(), place: place, date: HaulDate(year: 2026, month: 12, day: day), itemCount: 1)
    }

    @Test func keepsPlacesOnThePhone() async {
        let atSavers = haul(at: .savers, day: 12)
        store.hauls.append(atSavers)
        store.items = [saved(daysAgo: 1, haul: atSavers)]
        await open().load()
        store.isOffline = true

        let collection = open()
        await collection.load()

        #expect(collection.hauls == [atSavers])
        #expect(collection.hauls.first?.name == "Savers Brunswick")
        #expect(collection.places == [YourPlace(place: .savers, haulCount: 1)])
    }

    @Test func throwsAwayACopyFromBeforePlaces() async throws {
        // As the version before places kept it: items and hauls, and no places file.
        let haul = UUID()
        let items = #"[{"id":"\#(UUID())","batch":"\#(UUID())","haul":"\#(haul)","loggedAt":800000000,"#
            + #""position":0,"mainPhoto":"\#(UUID())","extraPhotos":[],"notes":""}]"#
        let hauls = #"[{"id":"\#(haul)","name":"Vinted","date":"2026-12-10","itemCount":1}]"#
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(items.utf8).write(to: folder.appending(path: "items.json"))
        try Data(hauls.utf8).write(to: folder.appending(path: "hauls.json"))
        store.isOffline = true
        let collection = open()

        await collection.load()

        #expect(collection.state == .failed)
    }

    @Test func yourPlacesAreMostRecentlyUsedFirstWithTheirHaulsCounted() async {
        let olderAtSavers = haul(at: .savers, day: 10)
        let atPin = haul(at: .pin, day: 11)
        let newerAtSavers = haul(at: .savers, day: 12)
        let vinted = haul("Vinted", day: 13)
        store.hauls = [olderAtSavers, atPin, newerAtSavers, vinted]
        store.items = [
            saved(daysAgo: 4, haul: olderAtSavers), saved(daysAgo: 3, haul: atPin),
            saved(daysAgo: 2, haul: newerAtSavers), saved(daysAgo: 1, haul: vinted),
        ]
        let collection = open()
        await collection.load()

        #expect(collection.places == [
            YourPlace(place: .savers, haulCount: 2), YourPlace(place: .pin, haulCount: 1),
        ])
    }

    @Test func aPlaceGoesWithItsLastHaul() async throws {
        let atPin = haul(at: .pin, day: 11)
        store.hauls.append(atPin)
        store.items = [saved(daysAgo: 1), saved(daysAgo: 2, haul: atPin)]
        let collection = open()
        await collection.load()
        #expect(collection.places.map(\.place) == [.pin])

        try await collection.delete(try #require(collection.state.items.first { $0.haul == atPin.id }))

        #expect(collection.places.isEmpty)
    }

    @Test func aSavedBatchsPlaceIsOneOfYours() async throws {
        store.items = [saved(daysAgo: 1)]
        let collection = open()
        await collection.load()

        try await collection.save(try batch(1, into: .new(at: .savers))) { _, _ in }

        #expect(collection.places == [YourPlace(place: .savers, haulCount: 1)])
        store.isOffline = true
        let nextTime = open()
        await nextTime.load()
        #expect(nextTime.places == collection.places)
    }

    @Test func aHaulShowsItsFirstThreeItemsInTheCollectionsOrder() async {
        let vinted = haul("Vinted", day: 10)
        store.hauls.append(vinted)
        let batch = UUID()
        let older = saved(daysAgo: 3), second = saved(daysAgo: 1, batch: batch, position: 1)
        let first = saved(daysAgo: 1, batch: batch, position: 0), oldest = saved(daysAgo: 5)
        let onlyOne = saved(daysAgo: 2, haul: vinted)
        store.items = [older, oldest, onlyOne, second, first]
        let collection = open()
        await collection.load()

        let recent = collection.recentHauls

        #expect(recent[0].firstItems.map(\.id) == [first.id, second.id, older.id])
        // Fewer than three leave the rest of the row empty.
        #expect(recent[1].firstItems.map(\.id) == [onlyOne.id])
    }

    // MARK: Photos and wiping

    /// An item on AWS with a link to its photo, as it comes in the list.
    private func withPhoto(link: String = "https://s3.example.com/one") -> SavedItem {
        let item = saved(daysAgo: 1)
        let linked = SavedItem(
            id: item.id, batch: item.batch, haul: item.haul, loggedAt: item.loggedAt, position: 0,
            mainPhoto: item.mainPhoto, smallPhoto: URL(string: link)!, extraPhotos: [], notes: "")
        store.photos[linked.smallPhoto!] = Self.jpeg
        return linked
    }

    fileprivate static let jpeg = UIGraphicsImageRenderer(size: CGSize(width: 30, height: 40))
        .image { _ in }.jpegData(compressionQuality: 0.8)!

    private func firstItem(_ collection: ItemCollection) -> Item? {
        if case .loaded(let items) = collection.state { items.first } else { nil }
    }

    @Test func downloadsAPhotoThatIsntOnThePhone() async throws {
        store.items = [withPhoto()]
        let collection = open()
        await collection.load()
        let item = try #require(firstItem(collection))

        #expect(await collection.photo(of: item) != nil)

        // And keeps it for offline.
        store.isOffline = true
        let nextTime = open()
        await nextTime.load()
        #expect(await nextTime.photo(of: item) != nil)
    }

    @Test func aPhotoThatCantBeDownloadedIsBlank() async throws {
        store.items = [withPhoto()]
        let collection = open()
        await collection.load()
        let item = try #require(firstItem(collection))
        store.isOffline = true

        #expect(await collection.photo(of: item) == nil)
    }

    @Test func doesntKeepAPhotoThatArrivesAfterSigningOut() async throws {
        store.items = [withPhoto()]
        let collection = open()
        await collection.load()
        let item = try #require(firstItem(collection))
        store.beforeDownloading = { [store] in store.isSignedIn = false }

        #expect(await collection.photo(of: item) == nil)
        store.isSignedIn = true
        store.isOffline = true
        #expect(await collection.photo(of: item) == nil)
    }

    // MARK: One item

    /// An item with one extra photo, whose full-size photos are on AWS.
    private func withExtraPhoto(notes: String = "") -> SavedItem {
        let item = saved(daysAgo: 1).with(extraPhotos: [UUID()], notes: notes)
        for photo in [item.mainPhoto] + item.extraPhotos { store.fullPhotos[photo] = Self.jpeg }
        return item
    }

    @Test func takesOnChangesMadeOnAnotherPhone() async throws {
        let item = withExtraPhoto(notes: "Wool")
        store.items = [item]
        let collection = open()
        await collection.load()
        store.items = [item.with(extraPhotos: item.extraPhotos, notes: "Wool, mended")]

        #expect(await collection.refresh(Item(item)) == .current)

        #expect(collection.item(item.id)?.notes == "Wool, mended")
        // And keeps them for offline.
        store.isOffline = true
        let nextTime = open()
        await nextTime.load()
        #expect(nextTime.item(item.id)?.notes == "Wool, mended")
    }

    @Test func anItemDeletedOnAnotherPhoneIsGone() async throws {
        let deleted = withExtraPhoto(), kept = withExtraPhoto()
        store.items = [deleted, kept]
        let collection = open()
        await collection.load()
        #expect(await collection.fullPhoto(deleted.extraPhotos[0], of: Item(deleted)) != nil)
        store.items = [kept]

        #expect(await collection.refresh(Item(deleted)) == .deleted)

        #expect(ids(collection) == [kept.id])
        #expect(collection.item(deleted.id) == nil)
        store.isOffline = true
        let nextTime = open()
        await nextTime.load()
        #expect(ids(nextTime) == [kept.id])
        // Its photos go too.
        #expect(await nextTime.fullPhoto(deleted.extraPhotos[0], of: Item(deleted)) == nil)
    }

    @Test func aListOnItsWayDoesntBringBackADeletedItem() async throws {
        let deleted = withExtraPhoto(), kept = withExtraPhoto()
        store.items = [deleted, kept]
        let collection = open()
        await collection.load()
        // A fetch of the whole list, from before it was deleted.
        store.holdsFetches = true
        let listing = Task { await collection.load() }
        while !store.isFetching { await Task.yield() }
        store.items = [kept]

        let refreshing = Task { await collection.refresh(Item(deleted)) }
        await store.answerFetches()
        await listing.value

        #expect(await refreshing.value == .deleted)
        #expect(ids(collection) == [kept.id])
    }

    @Test func offlineAnItemStaysAsItWas() async throws {
        let item = withExtraPhoto(notes: "Wool")
        store.items = [item]
        let collection = open()
        await collection.load()
        store.isOffline = true

        #expect(await collection.refresh(Item(item)) == .unreachable)

        #expect(collection.item(item.id)?.notes == "Wool")
    }

    // MARK: Editing and deleting

    @Test func showsAnEditOnceItsSavedAndKeepsItForOffline() async throws {
        let saved = withExtraPhoto(notes: "Wool")
        store.items = [saved]
        let collection = open()
        await collection.load()
        let label = BatchToSave.Photo(id: UUID(), file: try TestPhotos.file(width: 300, height: 400))
        let edit = EditToSave(extraPhotos: [.kept(saved.extraPhotos[0]), .new(label)], notes: "Wool, mended")

        #expect(try await collection.edit(Item(saved), to: edit) == .saved)

        #expect(collection.item(saved.id)?.notes == "Wool, mended")
        #expect(collection.item(saved.id)?.extraPhotos == [saved.extraPhotos[0], label.id])
        // The new photo was just sent, so it isn't downloaded again, even offline.
        store.isOffline = true
        let nextTime = open()
        await nextTime.load()
        let item = try #require(nextTime.item(saved.id))
        #expect(item.notes == "Wool, mended")
        #expect(await nextTime.fullPhoto(label.id, of: item) != nil)
    }

    @Test func anEditWhileFetchingIsntUndone() async throws {
        let saved = withExtraPhoto(notes: "Wool")
        store.items = [saved]
        let collection = open()
        await collection.load()
        store.holdsFetches = true
        let loading = Task { await collection.load() }
        while !store.isFetching { await Task.yield() }

        _ = try await collection.edit(Item(saved), to: EditToSave(extraPhotos: [], notes: "Wool, mended"))
        // The fetch answers with the list as it was before the edit.
        await store.answerFetches()
        await loading.value

        #expect(collection.item(saved.id)?.notes == "Wool, mended")
        // A fetch that starts after it has it anyway.
        await collection.load()
        #expect(collection.item(saved.id)?.notes == "Wool, mended")
    }

    @Test func aDeleteWhileFetchingIsntUndone() async throws {
        let deleted = withExtraPhoto(), kept = withExtraPhoto()
        store.items = [deleted, kept]
        let collection = open()
        await collection.load()
        store.holdsFetches = true
        let loading = Task { await collection.load() }
        while !store.isFetching { await Task.yield() }

        try await collection.delete(Item(deleted))
        await store.answerFetches()
        await loading.value

        #expect(ids(collection) == [kept.id])
        store.isOffline = true
        let nextTime = open()
        await nextTime.load()
        #expect(ids(nextTime) == [kept.id])
    }

    // MARK: Moving to another haul

    /// Moves an item, changing nothing else.
    private func move(_ item: SavedItem, to haul: ChosenHaul) -> EditToSave {
        EditToSave(extraPhotos: item.extraPhotos.map { .kept($0) }, notes: item.notes, haul: haul)
    }

    @Test func movingAnItemChangesBothHaulsCountsAndItsPlaceInTheCollection() async throws {
        let vinted = haul("Vinted", day: 10)
        store.hauls.append(vinted)
        let moved = saved(daysAgo: 1), stays = saved(daysAgo: 2), inVinted = saved(daysAgo: 3, haul: vinted)
        store.items = [moved, stays, inVinted]
        let collection = open()
        await collection.load()
        #expect(ids(collection) == [moved.id, stays.id, inVinted.id])

        #expect(try await collection.edit(Item(moved), to: move(moved, to: .saved(vinted))) == .saved)

        #expect(Set(collection.hauls) == [FakeItemStore.market.counting(1), vinted.counting(2)])
        #expect(collection.items(in: FakeItemStore.market.id).map(\.id) == [stays.id])
        // By its new haul's date.
        #expect(ids(collection) == [stays.id, moved.id, inVinted.id])
        #expect(collection.item(moved.id)?.haulName == "Vinted")
        #expect(collection.item(moved.id)?.loggedAt == moved.loggedAt)
        // And keeps it for offline.
        store.isOffline = true
        let nextTime = open()
        await nextTime.load()
        #expect(Set(nextTime.hauls) == Set(collection.hauls))
        #expect(nextTime.item(moved.id)?.haul == vinted.id)
    }

    @Test func movingAHaulsLastItemOutRemovesItAndItsPlace() async throws {
        let atSavers = haul(at: .savers, day: 10)
        store.hauls.append(atSavers)
        let moved = saved(daysAgo: 1, haul: atSavers)
        store.items = [moved, saved(daysAgo: 2)]
        let collection = open()
        await collection.load()

        _ = try await collection.edit(Item(moved), to: move(moved, to: .new(at: .pin)))

        #expect(collection.haul(atSavers.id) == nil)
        #expect(collection.hauls.count == 2)
        #expect(collection.places == [YourPlace(place: .pin, haulCount: 1)])
    }

    @Test func aMoveWhileFetchingIsntUndone() async throws {
        let moved = saved(daysAgo: 1), stays = saved(daysAgo: 2)
        store.items = [moved, stays]
        let collection = open()
        await collection.load()
        store.holdsFetches = true
        let loading = Task { await collection.load() }
        while !store.isFetching { await Task.yield() }
        let new = ChosenHaul.new(named: "Gift from Mum")

        _ = try await collection.edit(Item(moved), to: move(moved, to: new))
        // The fetch answers with the list as it was before the move.
        await store.answerFetches()
        await loading.value

        #expect(Set(collection.hauls) == [FakeItemStore.market.counting(1), new.haul.counting(1)])
        #expect(collection.item(moved.id)?.haulName == "Gift from Mum")
    }

    @Test func aMoveToARemovedHaulChangesNothingAndTakesTheHaulOut() async throws {
        let vinted = haul("Vinted", day: 10)
        store.hauls.append(vinted)
        let item = saved(daysAgo: 1)
        store.items = [item, saved(daysAgo: 2, haul: vinted)]
        let collection = open()
        await collection.load()
        // Its last item is deleted on another phone.
        store.items.removeAll { $0.haul == vinted.id }

        await #expect(throws: ItemStorage.Refusal.haulRemoved) {
            try await collection.edit(Item(item), to: move(item, to: .saved(vinted)))
        }
        await collection.load()

        #expect(collection.item(item.id)?.haul == FakeItemStore.market.id)
        #expect(collection.hauls == [FakeItemStore.market])
    }

    @Test func anItemMovedOnAnotherPhoneToAHaulThisOneDoesntHaveGetsIt() async throws {
        let item = saved(daysAgo: 1)
        store.items = [item]
        let collection = open()
        await collection.load()
        let vinted = haul("Vinted", day: 10)
        store.hauls.append(vinted)
        store.items = [item.with(haul: vinted.id)]

        #expect(await collection.refresh(Item(item)) == .current)
        for _ in 0..<100 where collection.haul(vinted.id) == nil { await Task.yield() }

        #expect(collection.haul(vinted.id) == vinted.counting(1))
        #expect(collection.item(item.id)?.haulName == "Vinted")
    }

    @Test func savingABatchAgainLeavesAMovedItemInItsNewHaul() async throws {
        store.items = [saved(daysAgo: 1)]
        let collection = open()
        await collection.load()
        let sent = try batch(2)
        let vinted = haul("Vinted", day: 10)
        store.hauls.append(vinted)
        // An earlier try worked without this phone hearing, and another phone moved one.
        store.movedSince = [sent.items[0].id: vinted.id]

        try await collection.save(sent) { _, _ in }
        for _ in 0..<100 where collection.haul(vinted.id) == nil { await Task.yield() }

        #expect(collection.item(sent.items[0].id)?.haul == vinted.id)
        #expect(collection.item(sent.items[1].id)?.haul == sent.haul.haul.id)
        #expect(collection.haul(vinted.id) == vinted.counting(1))
    }

    @Test func itemsMovedOnAnotherPhoneStayWhenTheirOldHaulTurnsOutToBeGone() async throws {
        let vinted = haul("Vinted", day: 10)
        store.hauls.append(vinted)
        let item = saved(daysAgo: 1, haul: vinted)
        store.items = [item, saved(daysAgo: 2)]
        let collection = open()
        await collection.load()
        store.items = store.items.map { $0.with(haul: FakeItemStore.market.id) }

        let details = HaulDetails(origin: .named("Depop"), date: vinted.date)
        #expect(try await collection.editHaul(vinted, to: details) == .deleted)
        for _ in 0..<100 where collection.item(item.id) == nil { await Task.yield() }

        #expect(collection.item(item.id)?.haul == FakeItemStore.market.id)
        #expect(collection.hauls == [FakeItemStore.market.counting(2)])
    }

    @Test func letsGoOfPhotosAnEditRemoved() async throws {
        let saved = withExtraPhoto()
        store.items = [saved]
        let collection = open()
        await collection.load()
        let removed = saved.extraPhotos[0]
        #expect(await collection.fullPhoto(removed, of: Item(saved)) != nil)

        _ = try await collection.edit(Item(saved), to: EditToSave(extraPhotos: [], notes: ""))

        store.isOffline = true
        #expect(await collection.fullPhoto(removed, of: Item(saved)) == nil)
    }

    @Test func anEditOfAnItemDeletedOnAnotherPhoneTakesItOut() async throws {
        let deleted = withExtraPhoto(), kept = withExtraPhoto()
        store.items = [deleted, kept]
        let collection = open()
        await collection.load()
        store.items = [kept]

        let edited = try await collection.edit(Item(deleted), to: EditToSave(extraPhotos: [], notes: "Mine"))

        #expect(edited == .deleted)
        #expect(ids(collection) == [kept.id])
    }

    @Test func anEditThatFailsChangesNothing() async throws {
        let saved = withExtraPhoto(notes: "Wool")
        store.items = [saved]
        let collection = open()
        await collection.load()
        store.isOffline = true

        await #expect(throws: URLError.self) {
            try await collection.edit(Item(saved), to: EditToSave(extraPhotos: [], notes: "Wool, mended"))
        }

        #expect(collection.item(saved.id)?.notes == "Wool")
        #expect(collection.item(saved.id)?.extraPhotos == saved.extraPhotos)
    }

    @Test func deletesAnItemFromThePhoneToo() async throws {
        let deleted = withExtraPhoto(), kept = withExtraPhoto()
        store.items = [deleted, kept]
        let collection = open()
        await collection.load()
        #expect(await collection.fullPhoto(deleted.extraPhotos[0], of: Item(deleted)) != nil)

        try await collection.delete(Item(deleted))

        #expect(ids(collection) == [kept.id])
        #expect(store.items.map(\.id) == [kept.id])
        store.isOffline = true
        let nextTime = open()
        await nextTime.load()
        #expect(ids(nextTime) == [kept.id])
        #expect(await nextTime.fullPhoto(deleted.extraPhotos[0], of: Item(deleted)) == nil)
    }

    @Test func deletingTheLastItemLeavesAnEmptyCollection() async throws {
        let only = withExtraPhoto()
        store.items = [only]
        let collection = open()
        await collection.load()

        try await collection.delete(Item(only))

        #expect(collection.state == .loaded([]))
    }

    // MARK: Editing and deleting a haul

    private static let depop = Haul(
        id: UUID(), name: "Depop", date: HaulDate(year: 2026, month: 12, day: 1), itemCount: 1)

    /// A collection with two items in the market's haul and one, older, in Depop's.
    private func openWithTwoHauls() async -> (collection: ItemCollection, market: [SavedItem], depop: SavedItem) {
        let market = [withExtraPhoto(), withExtraPhoto()], depop = saved(daysAgo: 9, haul: Self.depop)
        store.hauls = [FakeItemStore.market, Self.depop]
        store.items = market + [depop]
        let collection = open()
        await collection.load()
        return (collection, market, depop)
    }

    @Test func showsAHaulsEditOnceItsSavedAndKeepsItForOffline() async throws {
        let (collection, market, depop) = await openWithTwoHauls()
        let id = FakeItemStore.market.id
        let details = HaulDetails(origin: .place(.savers), date: HaulDate(year: 2026, month: 11, day: 30))

        #expect(try await collection.editHaul(FakeItemStore.market, to: details) == .saved)

        let edited = Haul(id: id, place: .savers, date: details.date, itemCount: 2)
        #expect(collection.haul(id) == edited)
        #expect(collection.places == [YourPlace(place: .savers, haulCount: 1)])
        // It's older than Depop's now, so it and its items moved after it.
        #expect(collection.recentHauls.map(\.id) == [Self.depop.id, id])
        #expect(ids(collection)?.first == depop.id)
        #expect(Set(ids(collection)?.dropFirst() ?? []) == Set(market.map(\.id)))
        store.isOffline = true
        let nextTime = open()
        await nextTime.load()
        #expect(nextTime.haul(id) == edited)
    }

    @Test func aPlaceNoHaulUsesAfterAnEditIsDropped() async throws {
        store.hauls = [Haul(id: FakeItemStore.market.id, place: .savers, date: FakeItemStore.market.date, itemCount: 1)]
        store.items = [saved(daysAgo: 0)]
        let collection = open()
        await collection.load()
        #expect(collection.places.map(\.place) == [.savers])

        _ = try await collection.editHaul(
            store.hauls[0], to: HaulDetails(origin: .named("Vinted"), date: FakeItemStore.market.date))

        #expect(collection.places.isEmpty)
    }

    @Test func aHaulsEditWhileFetchingIsntUndone() async throws {
        let (collection, _, _) = await openWithTwoHauls()
        let id = FakeItemStore.market.id
        store.holdsFetches = true
        let loading = Task { await collection.load() }
        while !store.isFetching { await Task.yield() }

        _ = try await collection.editHaul(
            FakeItemStore.market, to: HaulDetails(origin: .named("Garage sale"), date: Self.depop.date))
        // The fetch answers with the haul as it was before the edit.
        await store.answerFetches()
        await loading.value

        #expect(collection.haul(id)?.name == "Garage sale")
        #expect(collection.haul(id)?.date == Self.depop.date)
        // A fetch that starts after it has what AWS has, such as another phone's later edit.
        store.hauls[0] = Haul(id: id, name: "Yard sale", date: Self.depop.date, itemCount: 0)
        await collection.load()
        #expect(collection.haul(id)?.name == "Yard sale")
    }

    @Test func anEditOfAHaulDeletedOnAnotherPhoneTakesItOut() async throws {
        let (collection, _, depop) = await openWithTwoHauls()
        store.items = [depop]

        let edited = try await collection.editHaul(
            FakeItemStore.market, to: HaulDetails(origin: .named("Mine"), date: Self.depop.date))

        #expect(edited == .deleted)
        #expect(ids(collection) == [depop.id])
        #expect(collection.hauls.map(\.id) == [Self.depop.id])
    }

    @Test func aHaulsEditThatFailsChangesNothing() async throws {
        let (collection, _, _) = await openWithTwoHauls()
        store.isOffline = true

        await #expect(throws: URLError.self) {
            try await collection.editHaul(
                FakeItemStore.market, to: HaulDetails(origin: .named("Mine"), date: Self.depop.date))
        }

        #expect(collection.haul(FakeItemStore.market.id)?.name == FakeItemStore.market.name)
    }

    @Test func deletesAHaulItsItemsAndTheirPhotosFromThePhoneToo() async throws {
        let (collection, market, depop) = await openWithTwoHauls()
        #expect(await collection.fullPhoto(market[0].extraPhotos[0], of: Item(market[0])) != nil)

        try await collection.deleteHaul(FakeItemStore.market)

        #expect(ids(collection) == [depop.id])
        #expect(collection.hauls.map(\.id) == [Self.depop.id])
        store.isOffline = true
        let nextTime = open()
        await nextTime.load()
        #expect(ids(nextTime) == [depop.id])
        #expect(await nextTime.fullPhoto(market[0].extraPhotos[0], of: Item(market[0])) == nil)
    }

    @Test func aHaulsDeleteWhileFetchingIsntUndone() async throws {
        let (collection, _, depop) = await openWithTwoHauls()
        // Logged into it from another phone, so this one has never seen it.
        store.items.append(saved(daysAgo: 0))
        store.holdsFetches = true
        let loading = Task { await collection.load() }
        while !store.isFetching { await Task.yield() }

        try await collection.deleteHaul(FakeItemStore.market)
        await store.answerFetches()
        await loading.value

        #expect(ids(collection) == [depop.id])
        #expect(collection.hauls.map(\.id) == [Self.depop.id])
    }

    @Test func aHaulsDeleteCutOffPartwayTakesOutTheItemsThatWent() async throws {
        let (collection, market, depop) = await openWithTwoHauls()
        store.deletesBeforeCutOff = 1
        // A fetch underway has the list from before the delete, so it isn't enough.
        store.holdsFetches = true
        let loading = Task { await collection.load() }
        while !store.isFetching { await Task.yield() }

        await #expect(throws: ItemStorage.Refusal.self) { try await collection.deleteHaul(FakeItemStore.market) }
        await store.answerFetches()
        await loading.value
        for _ in 0..<1000 where ids(collection)?.count != 2 { await Task.yield() }

        #expect(Set(ids(collection) ?? []) == [market[1].id, depop.id])
        #expect(collection.haul(FakeItemStore.market.id)?.itemCount == 1)
    }

    @Test func aDeleteThatFailsKeepsTheItem() async throws {
        let saved = withExtraPhoto()
        store.items = [saved]
        let collection = open()
        await collection.load()
        store.isOffline = true

        await #expect(throws: URLError.self) { try await collection.delete(Item(saved)) }

        #expect(ids(collection) == [saved.id])
    }

    @Test func downloadsFullSizePhotosAndKeepsThem() async throws {
        let saved = withExtraPhoto()
        store.items = [saved]
        let collection = open()
        await collection.load()
        let item = try #require(collection.item(saved.id))

        #expect(await collection.fullPhoto(saved.mainPhoto, of: item) != nil)
        #expect(await collection.fullPhoto(saved.extraPhotos[0], of: item) != nil)
        // The links to both came at once.
        #expect(store.itemFetches == 1)

        // Opening it again doesn't download them again, even offline.
        store.isOffline = true
        let nextTime = open()
        await nextTime.load()
        #expect(await nextTime.fullPhoto(saved.extraPhotos[0], of: item) != nil)
        #expect(store.fullDownloads == 2)
    }

    @Test func aFullSizePhotoThatCantBeDownloadedIsNothing() async throws {
        let saved = withExtraPhoto()
        store.items = [saved]
        let collection = open()
        await collection.load()
        store.isOffline = true

        #expect(await collection.fullPhoto(saved.extraPhotos[0], of: Item(saved)) == nil)

        // Back online, trying again works.
        store.isOffline = false
        #expect(await collection.fullPhoto(saved.extraPhotos[0], of: Item(saved)) != nil)
    }

    @Test func doesntKeepAFullSizePhotoThatArrivesAfterSigningOut() async throws {
        let saved = withExtraPhoto()
        store.items = [saved]
        let collection = open()
        await collection.load()
        store.beforeDownloading = { [store] in store.isSignedIn = false }

        #expect(await collection.fullPhoto(saved.extraPhotos[0], of: Item(saved)) == nil)
        store.isSignedIn = true
        store.isOffline = true
        #expect(await collection.fullPhoto(saved.extraPhotos[0], of: Item(saved)) == nil)
    }

    @Test func getsNewFullSizeLinksOnceTheOldOnesRunOut() async throws {
        let saved = withExtraPhoto()
        store.items = [saved]
        let collection = open()
        await collection.load()
        _ = await collection.fullPhoto(saved.mainPhoto, of: Item(saved))

        clock.now += 56 * 60
        #expect(await collection.fullPhoto(saved.extraPhotos[0], of: Item(saved)) != nil)

        #expect(store.itemFetches == 2)
    }

    // MARK: Signing out while it's in use

    @Test func doesntKeepAListThatArrivesAfterSigningOut() async {
        store.items = [saved(daysAgo: 1)]
        store.beforeAnswering = { [store] in store.isSignedIn = false }
        await open().load()
        store.isSignedIn = true
        store.isOffline = true

        // The next person to sign in sees nothing of it.
        let nextTime = open()
        await nextTime.load()
        #expect(nextTime.state == .failed)
    }

    @Test func doesntKeepItemsSavedAsSomeoneWhoSignedOut() async throws {
        let collection = open()
        store.isOffline = true
        await collection.load()
        store.isOffline = false
        store.beforeAnswering = { [store] in store.isSignedIn = false }

        try? await collection.save(try batch(1)) { _, _ in }
        store.isSignedIn = true
        store.isOffline = true

        let nextTime = open()
        await nextTime.load()
        #expect(nextTime.state == .failed)
    }

    // MARK: Things happening at once

    @Test func aSaveWhileFetchingIsntLost() async throws {
        let old = saved(daysAgo: 1)
        store.items = [old]
        let collection = open()
        await collection.load()
        store.holdsFetches = true
        let loading = Task { await collection.load() }
        while !store.isFetching { await Task.yield() }
        let new = try batch(1)

        try await collection.save(new) { _, _ in }
        // The fetch answers with the list as it was before the save.
        await store.answerFetches()
        await loading.value

        #expect(ids(collection) == new.items.map(\.id) + [old.id])
    }

    @Test func getsNewLinksAfterOpeningOffline() async throws {
        let old = withPhoto(link: "https://s3.example.com/old")
        store.items = [old]
        await open().load()
        // Next time the app opens, offline, last time's links have run out.
        store.isOffline = true
        let collection = open()
        await collection.load()
        let item = try #require(firstItem(collection))
        store.isOffline = false
        store.photos = [:]
        let new = withPhoto(link: "https://s3.example.com/new")
        store.items = [SavedItem(
            id: old.id, batch: old.batch, haul: old.haul, loggedAt: old.loggedAt, position: 0,
            mainPhoto: old.mainPhoto, smallPhoto: new.smallPhoto, extraPhotos: [], notes: "")]

        #expect(await collection.photo(of: item) != nil)
    }

    @Test func offlineItDoesntKeepFetchingForNewLinks() async throws {
        store.items = [withPhoto(link: "https://s3.example.com/a"), withPhoto(link: "https://s3.example.com/b")]
        store.isOffline = true
        let collection = open()
        await collection.load()
        await open().load()
        store.isOffline = false
        await open().load()
        store.isOffline = true
        let fresh = open()
        await fresh.load()
        guard case .loaded(let items) = fresh.state else { return }
        let before = store.fetchCount

        for item in items { _ = await fresh.photo(of: item) }
        for item in items { _ = await fresh.photo(of: item) }

        #expect(store.fetchCount == before + 1)
    }

    @Test func getsNewLinksOnceTheOldOnesRunOut() async throws {
        let old = withPhoto(link: "https://s3.example.com/old")
        store.items = [old]
        let collection = open()
        await collection.load()
        let item = try #require(firstItem(collection))
        // The links last an hour.
        store.photos = [:]
        store.items = [withPhoto(link: "https://s3.example.com/new")].map { new in
            SavedItem(
                id: old.id, batch: old.batch, haul: old.haul, loggedAt: old.loggedAt, position: 0,
                mainPhoto: old.mainPhoto, smallPhoto: new.smallPhoto, extraPhotos: [], notes: "")
        }
        clock.now += 56 * 60

        #expect(await collection.photo(of: item) != nil)
    }

    @Test func keepsWorkingAfterTheCopyIsWiped() async throws {
        let collection = open()
        store.items = [saved(daysAgo: 1)]
        await collection.load()

        // As signing out does, while the collection is still open.
        try FileManager.default.removeItem(at: folder)
        try await collection.save(try batch(1)) { _, _ in }
        store.isOffline = true
        let nextTime = open()
        await nextTime.load()

        #expect(ids(nextTime)?.count == 2)
    }
}

extension Haul {
    fileprivate func counting(_ itemCount: Int) -> Haul {
        with(itemCount: itemCount)
    }
}

extension ItemCollection.State {
    fileprivate var items: [Item] {
        if case .loaded(let items) = self { items } else { [] }
    }
}

/// What time it is, as tests set it.
@MainActor
private final class Clock {
    var now = Date(timeIntervalSince1970: 1_797_000_000)
}

extension SavedItem {
    /// The same item with other extra photos and notes, as when it's edited, or in another
    /// haul, as when it's moved.
    fileprivate func with(extraPhotos: [UUID] = [], notes: String = "", haul: UUID? = nil) -> SavedItem {
        SavedItem(
            id: id, batch: batch, haul: haul ?? self.haul, loggedAt: loggedAt, position: position, mainPhoto: mainPhoto,
            smallPhoto: smallPhoto, extraPhotos: extraPhotos, notes: notes)
    }
}

/// Where items are kept on AWS.
@MainActor
private final class FakeItemStore {
    /// The haul items are in unless a test says otherwise.
    static let market = Haul(
        id: UUID(), name: "Camberwell Sunday Market", date: HaulDate(year: 2026, month: 12, day: 13),
        itemCount: 1)

    var isOffline = false
    var isSignedIn = true
    /// Fetches wait until `answerFetches()`, answering with the items as they were when asked.
    var holdsFetches = false
    private var heldFetches: [CheckedContinuation<Void, Never>] = []
    private(set) var fetchCount = 0
    /// Runs once, while a fetch or a save is on its way.
    var beforeAnswering: (() -> Void)?
    /// Small photos, by the links that download them.
    var photos: [URL: Data] = [:]
    /// Runs once, while a photo downloads.
    var beforeDownloading: (() -> Void)?
    /// Takes as long as it can to answer.
    var isSlow = false
    var items: [SavedItem] = []
    /// Each haul's name and date. Only those with items are listed, with how many.
    var hauls: [Haul] = [market]

    func fetch() async throws -> CollectionOnAWS {
        fetchCount += 1
        let answer = CollectionOnAWS(items: items, hauls: listedHauls)
        if isSlow { try await Task.sleep(for: .seconds(999)) }
        if holdsFetches { await withCheckedContinuation { heldFetches.append($0) } }
        beforeAnswering?()
        beforeAnswering = nil
        if isOffline { throw URLError(.notConnectedToInternet) }
        return answer
    }

    var isFetching: Bool { !heldFetches.isEmpty }

    private var listedHauls: [Haul] {
        hauls.compactMap { haul in
            let count = items.count { $0.haul == haul.id }
            return count == 0 ? nil : haul.with(itemCount: count)
        }
    }

    func answerFetches() async {
        holdsFetches = false
        for fetch in heldFetches { fetch.resume() }
        heldFetches = []
        for _ in 0..<20 { await Task.yield() }
    }

    /// Photos full size, by ID.
    var fullPhotos: [UUID: Data] = [:]
    private(set) var itemFetches = 0
    private(set) var fullDownloads = 0

    func fetchOne(_ id: UUID) async throws -> FetchedItem? {
        beforeAnswering?()
        beforeAnswering = nil
        if isOffline { throw URLError(.notConnectedToInternet) }
        itemFetches += 1
        guard let item = items.first(where: { $0.id == id }) else { return nil }
        let photos = [item.mainPhoto] + item.extraPhotos
        return FetchedItem(item: item, fullSize: Dictionary(uniqueKeysWithValues: photos.map {
            ($0, URL(string: "https://s3.example.com/full/\($0.uuidString)")!)
        }))
    }

    /// Saves an edit, as AWS would. Nothing if the item's gone.
    func edit(_ id: UUID, _ edit: EditToSave) async throws -> FetchedItem? {
        if isOffline { throw URLError(.notConnectedToInternet) }
        guard let index = items.firstIndex(where: { $0.id == id }) else { return nil }
        if let chosen = edit.haul {
            if chosen.isNew {
                hauls.append(chosen.haul)
            } else if !listedHauls.contains(where: { $0.id == chosen.haul.id }) {
                throw ItemStorage.Refusal.haulRemoved
            }
        }
        items[index] = items[index].with(
            extraPhotos: edit.extraPhotos.map(\.id), notes: edit.notes, haul: edit.haul?.haul.id)
        for photo in edit.newPhotos { fullPhotos[photo.id] = CollectionTests.jpeg }
        var edited = try await fetchOne(id)
        edited?.haul = listedHauls.first { $0.id == items[index].haul }
        return edited
    }

    func delete(_ id: UUID) async throws {
        if isOffline { throw URLError(.notConnectedToInternet) }
        items.removeAll { $0.id == id }
    }

    /// Saves an edit of a haul, as AWS would. Nothing if the haul's gone.
    func editHaul(_ id: UUID, to details: HaulDetails) async throws -> Haul? {
        if isOffline { throw URLError(.notConnectedToInternet) }
        guard listedHauls.contains(where: { $0.id == id }) else { return nil }
        hauls = hauls.map {
            $0.id == id ? Haul(id: id, origin: details.origin, date: details.date, itemCount: 0) : $0
        }
        return listedHauls.first { $0.id == id }
    }

    /// How many of a haul's items are deleted before AWS stops answering, if it does.
    var deletesBeforeCutOff: Int?

    func deleteHaul(_ id: UUID) async throws {
        if isOffline { throw URLError(.notConnectedToInternet) }
        for item in items.filter({ $0.haul == id }).prefix(deletesBeforeCutOff ?? .max) {
            items.removeAll { $0.id == item.id }
        }
        if deletesBeforeCutOff != nil { throw ItemStorage.Refusal.status(503) }
    }

    func downloadFull(_ link: URL) async throws -> Data {
        beforeDownloading?()
        beforeDownloading = nil
        if isOffline { throw URLError(.notConnectedToInternet) }
        guard let photo = UUID(uuidString: link.lastPathComponent).flatMap({ fullPhotos[$0] }) else {
            throw ItemStorage.Refusal.status(403)
        }
        fullDownloads += 1
        return photo
    }

    func download(_ item: SavedItem) async throws -> Data {
        beforeDownloading?()
        beforeDownloading = nil
        if isOffline { throw URLError(.notConnectedToInternet) }
        guard let link = item.smallPhoto, let photo = photos[link] else {
            throw ItemStorage.Refusal.status(403)
        }
        return photo
    }

    /// Items of the next batch that are in another haul by now, as when it's a retry.
    var movedSince: [UUID: UUID] = [:]

    /// Keeps the batch, as AWS would, logged an hour after the newest item.
    func save(_ batch: BatchToSave, progress: (Int, Int) -> Void) async throws -> BatchSaved {
        beforeAnswering?()
        beforeAnswering = nil
        if isOffline { throw URLError(.notConnectedToInternet) }
        let haul = batch.haul.haul
        if batch.haul.isNew {
            hauls.append(haul)
        } else if !listedHauls.contains(where: { $0.id == haul.id }) {
            throw ItemStorage.Refusal.haulRemoved
        }
        let loggedAt = (items.map(\.loggedAt).max() ?? .now).addingTimeInterval(3600)
        items += batch.items.enumerated().map { position, item in
            SavedItem(
                id: item.id, batch: batch.id, haul: movedSince[item.id] ?? haul.id, loggedAt: loggedAt,
                position: position,
                mainPhoto: item.mainPhoto.id, smallPhoto: nil, extraPhotos: [], notes: item.notes)
        }
        return BatchSaved(
            loggedAt: loggedAt, haul: listedHauls.first { $0.id == haul.id }!, itemHauls: movedSince)
    }
}

struct ZoomTests {
    let geometry = PhotoGridGeometry(
        screen: CGSize(width: 390, height: 844), count: 64, top: 100, bottom: 50)

    @Test func stopsAtOneAndFiveColumns() {
        #expect(geometry.zoom(tileWidth: 9999) == Zoom(.one))
        #expect(geometry.zoom(tileWidth: 1) == Zoom(.five))
    }

    @Test(arguments: [70, 90, 111, 150, 250, 350] as [CGFloat])
    func pinchedPhotoStaysUnderTheFingers(_ tileWidth: CGFloat) {
        // Mid-collection, at 3 columns, pinching the middle of photo 31.
        let start = geometry.frame(31, .three)
        let anchor = PinchAnchor(
            index: 31, fraction: CGPoint(x: 0.5, y: 0.5), point: CGPoint(x: start.midX, y: 400))
        let zoom = geometry.zoom(tileWidth: tileWidth)

        // Whichever of the two grids they mostly see.
        let level = zoom.settled(velocity: 0)
        let pinched = geometry.frame(31, level, zoom, anchor)
        let onScreen = pinched.offsetBy(dx: 0, dy: -geometry.scrolled(zoom, anchor))

        #expect(abs(pinched.width - tileWidth) < 0.01)
        #expect(abs(onScreen.midY - 400) < 0.01)
    }

    @Test(arguments: ZoomLevel.allCases)
    func lineUpWithTheScreenOnceZoomed(_ level: ZoomLevel) {
        // Pinching near the top, where the grid can't scroll far enough to stay put.
        let anchor = PinchAnchor(
            index: 2, fraction: CGPoint(x: 0.2, y: 0.9), point: CGPoint(x: 280, y: 700))

        for index in [0, 2, 40] {
            let zoomed = geometry.frame(index, level, Zoom(level), anchor)
            let resting = geometry.frame(index, level)
            #expect(abs(zoomed.minX - resting.minX) < 0.01)
            #expect(abs(zoomed.minY - resting.minY) < 0.01)
        }
    }

    @Test(arguments: ZoomLevel.allCases)
    func fitsTheScreenAtEachLevel(_ level: ZoomLevel) {
        let first = geometry.frame(0, level)
        let lastInRow = geometry.frame(level.columns - 1, level)
        let nextRow = geometry.frame(level.columns, level)

        #expect(first.origin == CGPoint(x: 20, y: 100))
        #expect(abs(lastInRow.maxX - 370) < 0.01)
        #expect(nextRow.minX == 20)
        #expect(nextRow.minY > first.maxY)
    }

    @Test func snapsToTheNearestLevel() {
        #expect(Zoom(from: .one, to: .three, progress: 0.4).settled(velocity: 0) == .one)
        #expect(Zoom(from: .one, to: .three, progress: 0.6).settled(velocity: 0) == .three)
    }

    @Test func aFlickDecidesTheLevel() {
        let zoom = Zoom(from: .three, to: .five, progress: 0.5)
        #expect(zoom.settled(velocity: 3) == .three)
        #expect(zoom.settled(velocity: -3) == .five)
    }
}
