import Foundation
import Testing
import UniformTypeIdentifiers
@testable import Thrix

@MainActor
struct ItemStorageTests {
    let phone: FakePhone
    let session: Session
    let storage: ItemStorage

    init() async throws {
        phone = try FakePhone()
        session = try await phone.launchAppSignedIn()
        storage = phone.itemStorage(for: session)
    }

    /// Two items: a coat with notes and an extra photo, then a scarf. They go in a new
    /// haul unless another is given.
    private func coatAndScarf(into haul: ChosenHaul = .new(named: "Vinted")) throws -> BatchToSave {
        let photo = { BatchToSave.Photo(id: UUID(), file: try TestPhotos.file(width: 3000, height: 4000)) }
        return BatchToSave(id: UUID(), haul: haul, items: [
            .init(id: UUID(), mainPhoto: try photo(), extraPhotos: [try photo()], notes: "Wool, $12"),
            .init(id: UUID(), mainPhoto: try photo(), extraPhotos: [], notes: ""),
        ])
    }

    @Test func savesEveryItemInOrder() async throws {
        let batch = try coatAndScarf()

        try await storage.save(batch) { _, _ in }

        let saved = try #require(phone.api.batches[batch.id])
        #expect(saved.map { UUID(uuidString: $0["id"] as? String ?? "") } == batch.items.map(\.id))
        #expect(saved.map { $0["notes"] as? String } == ["Wool, $12", ""])
    }

    @Test func sendsEachPhotoWithASmallCopyOfEachMainPhoto() async throws {
        let batch = try coatAndScarf()
        let coat = batch.items[0]

        try await storage.save(batch) { _, _ in }

        // Straight to S3, which never sees the sign-in token.
        let full = try #require(phone.s3.files[FakeBackend.key(coat.mainPhoto.id, "full")])
        let small = try #require(phone.s3.files[FakeBackend.key(coat.mainPhoto.id, "small")])
        #expect(TestPhotos.Inside(full).type == UTType.jpeg.identifier)
        #expect(TestPhotos.Inside(full).height == 3000)
        #expect(TestPhotos.Inside(small).width == 1200)
        #expect(phone.s3.has(coat.extraPhotos[0].id, "full"))
        #expect(!phone.s3.has(coat.extraPhotos[0].id, "small"))
        #expect(phone.s3.files.count == 5)
    }

    @Test func countsThePhotosAsTheyArrive() async throws {
        var counts: [String] = []

        try await storage.save(try coatAndScarf()) { done, total in counts.append("\(done) of \(total)") }

        #expect(counts == ["0 of 3", "1 of 3", "2 of 3", "3 of 3"])
    }

    @Test func tryingAgainOnlySendsWhatsMissing() async throws {
        let batch = try coatAndScarf()
        let scarf = batch.items[1].mainPhoto.id
        phone.s3.failingKeys = [FakeBackend.key(scarf, "full")]
        await #expect(throws: URLError.self) { try await storage.save(batch) { _, _ in } }
        phone.s3.failingKeys = []
        // Photos sent at the same time as the scarf may or may not have arrived.
        let arrived = Set(phone.s3.files.keys)
        let photos = batch.items.flatMap { [$0.mainPhoto.id] + $0.extraPhotos.map(\.id) }
        let needed = batch.items.flatMap { item in
            [FakeBackend.key(item.mainPhoto.id, "full"), FakeBackend.key(item.mainPhoto.id, "small")]
                + item.extraPhotos.map { FakeBackend.key($0.id, "full") }
        }
        let whole = photos.count { photo in
            needed.filter { $0.contains(photo.uuidString.lowercased()) }.allSatisfy(arrived.contains)
        }
        let before = phone.s3.arrivals.count
        var counts: [String] = []

        try await storage.save(batch) { done, total in counts.append("\(done) of \(total)") }

        #expect(Set(phone.s3.arrivals.dropFirst(before)) == Set(needed).subtracting(arrived))
        #expect(phone.s3.arrivals.dropFirst(before).contains(FakeBackend.key(scarf, "full")))
        #expect(counts.first == "\(whole) of 3")
        #expect(phone.api.batches[batch.id]?.count == 2)
    }

    @Test func stopsEveryUploadBeforeGivingUp() async throws {
        let batch = try coatAndScarf()
        phone.s3.uploadTime = .milliseconds(300)
        phone.s3.failingKeys = [FakeBackend.key(batch.items[1].mainPhoto.id, "full")]

        await #expect(throws: URLError.self) { try await storage.save(batch) { _, _ in } }

        // A late one would land on top of the next try's photos, with the unsaved tag.
        #expect(phone.s3.inFlight == 0)
        let arrived = phone.s3.files.count
        try await Task.sleep(for: .milliseconds(500))
        #expect(phone.s3.files.count == arrived)
    }

    @Test func checksTheDailyCapBeforeSendingAnyPhotos() async throws {
        phone.api.loggedToday = 99

        await #expect(throws: ItemStorage.Refusal.dailyCap(100)) {
            try await storage.save(try coatAndScarf()) { _, _ in }
        }
        #expect(phone.s3.posts.isEmpty)
    }

    @Test func saysWhenItsOffline() async throws {
        phone.s3.offline = true

        await #expect(throws: URLError.self) { try await storage.save(try coatAndScarf()) { _, _ in } }
        #expect(phone.api.batches.isEmpty)
    }

    // MARK: Hauls

    @Test func makesANewHaulWithTheBatch() async throws {
        let haul = ChosenHaul.new(named: "Gift from Mum", date: HaulDate(year: 2026, month: 12, day: 12))

        let saved = try await storage.save(try coatAndScarf(into: haul)) { _, _ in }

        #expect(saved.haul == Haul(
            id: haul.haul.id, name: "Gift from Mum", date: HaulDate(year: 2026, month: 12, day: 12),
            itemCount: 2))
        #expect(try await storage.collection().hauls == [saved.haul])
    }

    @Test func addsToAHaulAlreadySaved() async throws {
        let first = try await storage.save(try coatAndScarf()) { _, _ in }

        let second = try await storage.save(try coatAndScarf(into: .saved(first.haul))) { _, _ in }

        #expect(second.haul.id == first.haul.id)
        #expect(second.haul.itemCount == 4)
        #expect(try await storage.collection().hauls.map(\.itemCount) == [4])
    }

    @Test func savingAgainKeepsTheHaulItWasFirstSavedIn() async throws {
        let batch = try coatAndScarf()
        let first = try await storage.save(batch) { _, _ in }
        let other = BatchToSave(id: batch.id, haul: .new(named: "Other"), items: batch.items)

        let again = try await storage.save(other) { _, _ in }

        #expect(again.haul == first.haul)
        #expect(try await storage.collection().hauls == [first.haul])
    }

    @Test func savingAgainSaysWhichItemsHaveMovedSince() async throws {
        let batch = try coatAndScarf()
        let first = try await storage.save(batch) { _, _ in }
        let new = ChosenHaul.new(named: "Depop")
        let coat = batch.items[0], scarf = batch.items[1]
        _ = try await storage.edit(
            coat.id, to: EditToSave(extraPhotos: [.kept(coat.extraPhotos[0].id)], notes: "", haul: new))

        let again = try await storage.save(batch) { _, _ in }

        #expect(first.itemHauls == [coat.id: first.haul.id, scarf.id: first.haul.id])
        #expect(again.itemHauls == [coat.id: new.haul.id, scarf.id: first.haul.id])
    }

    @Test func saysWhenTheHaulWasRemoved() async throws {
        let first = try await storage.save(try coatAndScarf()) { _, _ in }
        for item in try await storage.collection().items { try await storage.delete(item.id) }
        #expect(try await storage.collection().hauls.isEmpty)

        await #expect(throws: ItemStorage.Refusal.haulRemoved) {
            try await storage.save(try coatAndScarf(into: .saved(first.haul))) { _, _ in }
        }
    }

    // MARK: Places

    @Test func makesANewHaulAtAPlaceWithTheBatch() async throws {
        let haul = ChosenHaul.new(at: .savers, date: HaulDate(year: 2026, month: 12, day: 12))

        let saved = try await storage.save(try coatAndScarf(into: haul)) { _, _ in }

        #expect(saved.haul == Haul(
            id: haul.haul.id, place: .savers, date: HaulDate(year: 2026, month: 12, day: 12), itemCount: 2))
        #expect(saved.haul.name == "Savers Brunswick")
        #expect(try await storage.collection().hauls == [saved.haul])
    }

    @Test func sendsANewHaulsPlaceInFullWithNoName() async throws {
        let haul = ChosenHaul.new(at: .savers)

        try await storage.save(try coatAndScarf(into: haul)) { _, _ in }

        let sent = try #require(phone.api.sentHauls.first)
        #expect(sent["name"] == nil)
        #expect(sent["date"] as? String == "2026-12-14")
        let place = try #require(sent["place"] as? [String: Any])
        #expect(place["id"] as? String == Place.savers.id.uuidString.lowercased())
        #expect(place["name"] as? String == "Savers Brunswick")
        #expect(place["latitude"] as? Double == -37.7679)
        #expect(place["longitude"] as? Double == 144.9614)
        #expect(place["area"] as? String == "Brunswick")
        #expect(place["source"] as? String == "apple")
        #expect(place["appleId"] as? String == "I5A2B")
    }

    @Test func sendsANamedHaulWithNoPlace() async throws {
        try await storage.save(try coatAndScarf(into: .new(named: "Vinted"))) { _, _ in }

        let sent = try #require(phone.api.sentHauls.first)
        #expect(sent["name"] as? String == "Vinted")
        #expect(sent["place"] == nil)
    }

    @Test func sendsACustomPinWithNoAppleIDAndAnEmptyArea() async throws {
        let saved = try await storage.save(try coatAndScarf(into: .new(at: .pin))) { _, _ in }

        let place = try #require(phone.api.sentHauls.first?["place"] as? [String: Any])
        #expect(place["source"] as? String == "pin")
        #expect(place["area"] as? String == "")
        #expect(place.keys.contains("appleId") == false)
        #expect(saved.haul.place == .pin)
    }

    @Test func sendsAPlaceAlreadySavedInFullAgain() async throws {
        try await storage.save(try coatAndScarf(into: .new(at: .savers))) { _, _ in }

        try await storage.save(try coatAndScarf(into: .new(at: .savers))) { _, _ in }

        let places = phone.api.sentHauls.compactMap { $0["place"] as? [String: Any] }
        #expect(places.count == 2)
        #expect(places.map { $0["name"] as? String } == ["Savers Brunswick", "Savers Brunswick"])
        #expect(try await storage.collection().hauls.map(\.place) == [.savers, .savers])
    }

    @Test func addsToAHaulAtAPlaceByItsIDAlone() async throws {
        let first = try await storage.save(try coatAndScarf(into: .new(at: .savers))) { _, _ in }

        let second = try await storage.save(try coatAndScarf(into: .saved(first.haul))) { _, _ in }

        #expect(phone.api.sentHauls.last?.keys.sorted() == ["id"])
        #expect(second.haul == first.haul.with(itemCount: 4))
    }

    @Test func aPlaceKeepsTheDetailsAWSHasForIt() async throws {
        try await storage.save(try coatAndScarf(into: .new(at: .savers))) { _, _ in }
        // The same place, as another version of the app might have sent it.
        let renamed = Place(
            id: Place.savers.id, name: "Savers", latitude: 0, longitude: 0, area: "", source: .apple,
            appleId: nil)

        let saved = try await storage.save(try coatAndScarf(into: .new(at: renamed))) { _, _ in }

        #expect(saved.haul.place == .savers)
    }

    // MARK: The collection

    @Test func fetchesEverySavedItem() async throws {
        let batch = try coatAndScarf()
        phone.api.now = Date(timeIntervalSince1970: 1_797_000_000.25)
        try await storage.save(batch) { _, _ in }

        let collection = try await storage.collection()

        let items = collection.items
        let coat = try #require(items.first { $0.id == batch.items[0].id })
        let scarf = try #require(items.first { $0.id == batch.items[1].id })
        #expect(items.count == 2)
        #expect(coat.batch == batch.id && scarf.batch == batch.id)
        #expect((coat.position, scarf.position) == (0, 1))
        #expect(coat.loggedAt == Date(timeIntervalSince1970: 1_797_000_000.25))
        #expect(coat.loggedAt == scarf.loggedAt)
        #expect(coat.notes == "Wool, $12")
        #expect(coat.mainPhoto == batch.items[0].mainPhoto.id)
        #expect(coat.extraPhotos == [batch.items[0].extraPhotos[0].id])
        #expect(coat.smallPhoto?.path().hasSuffix(FakeBackend.key(coat.mainPhoto, "small")) == true)
    }

    @Test func fetchesEveryPage() async throws {
        phone.api.pageSize = 1
        try await storage.save(try coatAndScarf()) { _, _ in }
        try await storage.save(try coatAndScarf()) { _, _ in }

        let items = try await storage.collection().items

        #expect(Set(items.map(\.id)).count == 4)
    }

    @Test func anEmptyCollection() async throws {
        #expect(try await storage.collection().items.isEmpty)
    }

    @Test func downloadsASmallPhoto() async throws {
        let batch = try coatAndScarf()
        try await storage.save(batch) { _, _ in }
        let coat = try #require(try await storage.collection().items.first { $0.id == batch.items[0].id })

        let photo = try await storage.smallPhoto(of: coat)

        #expect(photo == phone.s3.files[FakeBackend.key(coat.mainPhoto, "small")])
    }

    @Test func saysWhenAPhotoCantBeDownloaded() async throws {
        let batch = try coatAndScarf()
        try await storage.save(batch) { _, _ in }
        let coat = try #require(try await storage.collection().items.first { $0.id == batch.items[0].id })
        phone.s3.offline = true

        await #expect(throws: URLError.self) { try await storage.smallPhoto(of: coat) }
    }

    // MARK: One item

    @Test func fetchesOneItemWithLinksToItsFullSizePhotos() async throws {
        let batch = try coatAndScarf()
        try await storage.save(batch) { _, _ in }
        let coat = batch.items[0]
        let back = coat.extraPhotos[0].id

        let fetched = try #require(try await storage.item(coat.id))

        #expect(fetched.item.id == coat.id)
        #expect(fetched.item.notes == "Wool, $12")
        #expect(fetched.item.extraPhotos == [back])
        #expect(Set(fetched.fullSize.keys) == [coat.mainPhoto.id, back])
        let photo = try await storage.fullPhoto(at: try #require(fetched.fullSize[back]))
        #expect(photo == phone.s3.files[FakeBackend.key(back, "full")])
    }

    @Test func anItemThatIsntThereIsNothing() async throws {
        try await storage.save(try coatAndScarf()) { _, _ in }

        #expect(try await storage.item(UUID()) == nil)
    }

    @Test func aBackendWithoutTheRouteDoesntMeanItWasDeleted() async throws {
        let batch = try coatAndScarf()
        try await storage.save(batch) { _, _ in }
        phone.api.hasItemRoute = false

        await #expect(throws: ItemStorage.Refusal.status(404)) { try await storage.item(batch.items[0].id) }
    }

    @Test func saysWhenAnItemCantBeFetched() async throws {
        let batch = try coatAndScarf()
        try await storage.save(batch) { _, _ in }
        phone.api.offline = true

        await #expect(throws: URLError.self) { try await storage.item(batch.items[0].id) }
    }

    // MARK: Editing and deleting

    @Test func editsAnItemSendingOnlyItsNewPhotos() async throws {
        let batch = try coatAndScarf()
        try await storage.save(batch) { _, _ in }
        let coat = batch.items[0]
        let back = coat.extraPhotos[0].id
        let label = BatchToSave.Photo(id: UUID(), file: try TestPhotos.file(width: 3000, height: 4000))
        let sent = phone.s3.posts.count

        let edited = try #require(
            try await storage.edit(coat.id, to: EditToSave(extraPhotos: [.new(label), .kept(back)], notes: "Wool, $10")))

        #expect(edited.item.extraPhotos == [label.id, back])
        #expect(edited.item.notes == "Wool, $10")
        #expect(Set(edited.fullSize.keys) == [coat.mainPhoto.id, label.id, back])
        #expect(phone.s3.posts.count == sent + 1)
        #expect(phone.s3.has(label.id, "full"))
        let fetched = try #require(try await storage.item(coat.id))
        #expect(fetched.item.extraPhotos == [label.id, back])
    }

    @Test func anEditOfAnItemDeletedElsewhereIsNothing() async throws {
        let batch = try coatAndScarf()
        try await storage.save(batch) { _, _ in }
        let coat = batch.items[0]
        try await storage.delete(coat.id)

        #expect(try await storage.edit(coat.id, to: EditToSave(extraPhotos: [], notes: "")) == nil)
    }

    @Test func movesAnItemToAHaulAlreadySavedByItsIDAlone() async throws {
        let batch = try coatAndScarf(), other = try coatAndScarf(into: .new(at: .savers))
        try await storage.save(batch) { _, _ in }
        let savers = try await storage.save(other) { _, _ in }.haul

        let edited = try #require(try await storage.edit(
            batch.items[0].id, to: EditToSave(extraPhotos: [], notes: "Wool", haul: .saved(savers))))

        #expect(edited.item.haul == savers.id)
        #expect(edited.item.notes == "Wool")
        #expect(edited.haul == savers.with(itemCount: 3))
        #expect((phone.api.sentEdits.last?["haul"] as? [String: Any])?.keys.sorted() == ["id"])
        let hauls = try await storage.collection().hauls
        #expect(Set(hauls) == [savers.with(itemCount: 3), batch.haul.haul.with(itemCount: 1)])
    }

    @Test func movesAnItemToANewHaulMadeWithTheEdit() async throws {
        let batch = try coatAndScarf()
        try await storage.save(batch) { _, _ in }
        let new = ChosenHaul.new(at: .savers, date: HaulDate(year: 2026, month: 12, day: 1))

        let edited = try #require(try await storage.edit(
            batch.items[0].id, to: EditToSave(extraPhotos: [], notes: "", haul: new)))

        #expect(edited.haul == new.haul.with(itemCount: 1))
        let sent = try #require(phone.api.sentEdits.last?["haul"] as? [String: Any])
        #expect(sent["date"] as? String == "2026-12-01")
        #expect((sent["place"] as? [String: Any])?["name"] as? String == "Savers Brunswick")
        #expect(try await storage.collection().hauls.contains(new.haul.with(itemCount: 1)))
    }

    @Test func anEditWithNoMoveSendsNoHaul() async throws {
        let batch = try coatAndScarf()
        let vinted = try await storage.save(batch) { _, _ in }.haul

        let edited = try #require(
            try await storage.edit(batch.items[0].id, to: EditToSave(extraPhotos: [], notes: "Wool")))

        #expect(phone.api.sentEdits.last?.keys.sorted() == ["extraPhotos", "notes"])
        #expect(edited.haul == vinted)
    }

    @Test func saysWhenTheHaulAnItemIsMovingToWasRemoved() async throws {
        let batch = try coatAndScarf(), gone = try coatAndScarf(into: .new(named: "Depop"))
        try await storage.save(batch) { _, _ in }
        let depop = try await storage.save(gone) { _, _ in }.haul
        try await storage.deleteHaul(depop.id)

        await #expect(throws: ItemStorage.Refusal.haulRemoved) {
            try await storage.edit(
                batch.items[0].id, to: EditToSave(extraPhotos: [], notes: "", haul: .saved(depop)))
        }
    }

    @Test func deletesAnItemAndItsPhotos() async throws {
        let batch = try coatAndScarf()
        try await storage.save(batch) { _, _ in }
        let coat = batch.items[0]

        try await storage.delete(coat.id)

        #expect(try await storage.item(coat.id) == nil)
        #expect(try await storage.collection().items.map(\.id) == [batch.items[1].id])
        #expect(!phone.s3.has(coat.mainPhoto.id, "full"))
        // Deleting it again counts as done.
        try await storage.delete(coat.id)
    }

    @Test func saysWhenAnItemCantBeEditedOrDeleted() async throws {
        let batch = try coatAndScarf()
        try await storage.save(batch) { _, _ in }
        phone.api.offline = true

        await #expect(throws: URLError.self) {
            try await storage.edit(batch.items[0].id, to: EditToSave(extraPhotos: [], notes: ""))
        }
        await #expect(throws: URLError.self) { try await storage.delete(batch.items[0].id) }
    }

    // MARK: Editing and deleting a haul

    @Test func renamesAHaulAndChangesItsDate() async throws {
        let batch = try coatAndScarf()
        try await storage.save(batch) { _, _ in }
        let id = batch.haul.haul.id
        let date = HaulDate(year: 2026, month: 12, day: 10)

        let edited = try await storage.editHaul(id, to: HaulDetails(origin: .named("Depop"), date: date))

        #expect(edited == Haul(id: id, name: "Depop", date: date, itemCount: 2))
        #expect(try await storage.collection().hauls == [edited])
        let sent = try #require(phone.api.sentHaulEdits.first)
        #expect(Set(sent.keys) == ["name", "date"])
        #expect(sent["date"] as? String == "2026-12-10")
    }

    @Test func movesAHaulToAPlaceSentInFull() async throws {
        let batch = try coatAndScarf()
        try await storage.save(batch) { _, _ in }
        let haul = batch.haul.haul

        let edited = try await storage.editHaul(haul.id, to: HaulDetails(origin: .place(.savers), date: haul.date))

        #expect(edited == Haul(id: haul.id, place: .savers, date: haul.date, itemCount: 2))
        let sent = try #require(phone.api.sentHaulEdits.first)
        #expect(Set(sent.keys) == ["place", "date"])
        let place = try #require(sent["place"] as? [String: Any])
        #expect(Set(place.keys) == ["id", "name", "latitude", "longitude", "area", "source", "appleId"])
    }

    @Test func anEditOfAHaulDeletedElsewhereIsNothing() async throws {
        let details = HaulDetails(origin: .named("Depop"), date: HaulDate(year: 2026, month: 12, day: 10))

        #expect(try await storage.editHaul(UUID(), to: details) == nil)
    }

    @Test func deletesAHaulAndItsItems() async throws {
        let batch = try coatAndScarf(), kept = try coatAndScarf(into: .new(named: "Depop"))
        try await storage.save(batch) { _, _ in }
        try await storage.save(kept) { _, _ in }

        try await storage.deleteHaul(batch.haul.haul.id)

        let collection = try await storage.collection()
        #expect(collection.hauls.map(\.id) == [kept.haul.haul.id])
        #expect(Set(collection.items.map(\.id)) == Set(kept.items.map(\.id)))
        // Deleting it again counts as done.
        try await storage.deleteHaul(batch.haul.haul.id)
    }

    @Test func saysWhenAHaulCantBeEditedOrDeleted() async throws {
        phone.api.offline = true
        let details = HaulDetails(origin: .named("Depop"), date: HaulDate(year: 2026, month: 12, day: 10))

        await #expect(throws: URLError.self) { try await storage.editHaul(UUID(), to: details) }
        await #expect(throws: URLError.self) { try await storage.deleteHaul(UUID()) }
    }
}
