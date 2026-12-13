import Foundation
import Testing
import UIKit
@testable import Thrix

@MainActor
struct CollectionTests {
    /// Where the phone keeps its copy of the collection.
    private let folder: URL
    private let store = FakeItemStore()

    init() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    }

    /// Opening the collection, as when the app opens.
    private func open() -> ItemCollection {
        ItemCollection(copy: PhoneCopy(folder: folder), fetchItems: store.fetch, saveItems: store.save)
    }

    private func saved(daysAgo: Double, batch: UUID = UUID(), position: Int = 0) -> SavedItem {
        SavedItem(
            id: UUID(), batch: batch, loggedAt: Date(timeIntervalSince1970: 1_797_000_000 - daysAgo * 86400),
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

    @Test func anEmptyCollectionIsACopyToo() async {
        await open().load()
        store.isOffline = true

        let collection = open()
        await collection.load()

        #expect(collection.state == .loaded([]))
    }

    // MARK: Saving

    private func batch(_ count: Int) throws -> BatchToSave {
        BatchToSave(id: UUID(), items: try (0..<count).map { index in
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

    // MARK: Photos and wiping

    @Test func aPhotoThatIsntOnThePhoneIsBlank() async {
        store.items = [saved(daysAgo: 1)]
        let collection = open()
        await collection.load()
        guard case .loaded(let items) = collection.state else { return }

        #expect(await collection.photo(of: items[0]) == nil)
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

/// Where items are kept on AWS.
@MainActor
private final class FakeItemStore {
    var isOffline = false
    /// Takes as long as it can to answer.
    var isSlow = false
    var items: [SavedItem] = []

    func fetch() async throws -> [SavedItem] {
        if isSlow { try await Task.sleep(for: .seconds(999)) }
        if isOffline { throw URLError(.notConnectedToInternet) }
        return items
    }

    /// Keeps the batch, as AWS would, logged an hour after the newest item.
    func save(_ batch: BatchToSave, progress: (Int, Int) -> Void) async throws {
        if isOffline { throw URLError(.notConnectedToInternet) }
        let loggedAt = (items.map(\.loggedAt).max() ?? .now).addingTimeInterval(3600)
        items += batch.items.enumerated().map { position, item in
            SavedItem(
                id: item.id, batch: batch.id, loggedAt: loggedAt, position: position,
                mainPhoto: item.mainPhoto.id, smallPhoto: nil, extraPhotos: [], notes: item.notes)
        }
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
