import Foundation
import Testing
import UIKit
@testable import Thrix

@MainActor
struct CollectionTests {
    private struct Offline: Error {}

    private func item(daysAgo: Double) -> Item {
        Item(id: UUID(), mainPhoto: UIImage(), loggedAt: Date(timeIntervalSinceNow: -daysAgo * 86400))
    }

    @Test func showsNewestFirst() async {
        let old = item(daysAgo: 9), new = item(daysAgo: 1)
        let collection = ItemCollection(fetchItems: { [old, new] }, saveItems: { _, _, _ in })
        #expect(collection.state == .loading)

        await collection.load()

        #expect(collection.state == .loaded([new, old]))
    }

    @Test func canTryAgainAfterFailing() async {
        var offline = true
        let collection = ItemCollection {
            if offline { throw Offline() }
            return []
        } saveItems: { _, _, _ in }
        await collection.load()
        #expect(collection.state == .failed)

        offline = false
        await collection.load()
        #expect(collection.state == .loaded([]))
    }

    @Test func keepsItemsWhenRefreshingFails() async {
        let only = item(daysAgo: 1)
        var offline = false
        let collection = ItemCollection {
            if offline { throw Offline() }
            return [only]
        } saveItems: { _, _, _ in }
        await collection.load()

        offline = true
        await collection.load()

        #expect(collection.state == .loaded([only]))
    }

    @Test func savedItemsComeFirstInTheOrderTheyWerePicked() async throws {
        let old = item(daysAgo: 1)
        let store = FakeItemStore(items: [old])
        let collection = ItemCollection(fetchItems: store.fetch, saveItems: store.save)
        await collection.load()
        let first = item(daysAgo: 0), second = Item(
            id: UUID(), mainPhoto: UIImage(), loggedAt: first.loggedAt)

        try await collection.save([first, second])
        #expect(collection.state == .loaded([first, second, old]))

        // They're still there the next time it loads.
        await collection.load()
        #expect(collection.state == .loaded([first, second, old]))
    }

    @Test func savingIntoAnEmptyCollection() async throws {
        let store = FakeItemStore(items: [])
        let collection = ItemCollection(fetchItems: store.fetch, saveItems: store.save)
        await collection.load()
        let new = item(daysAgo: 0)

        try await collection.save([new])

        #expect(collection.state == .loaded([new]))
    }

    @Test func savedItemsShowEvenIfTheCollectionHadntLoaded() async throws {
        let old = item(daysAgo: 1), new = item(daysAgo: 0)
        let store = FakeItemStore(items: [old])
        store.isOffline = true
        let collection = ItemCollection(fetchItems: store.fetch, saveItems: store.save)
        await collection.load()
        #expect(collection.state == .failed)

        store.isOffline = false
        try await collection.save([new])

        #expect(collection.state == .loaded([new, old]))
    }

    @Test func nothingIsAddedWhenSavingFails() async {
        let old = item(daysAgo: 1), new = item(daysAgo: 0)
        let store = FakeItemStore(items: [old])
        let collection = ItemCollection(fetchItems: store.fetch, saveItems: store.save)
        await collection.load()

        store.isOffline = true
        await #expect(throws: URLError.self) { try await collection.save([new]) }

        #expect(collection.state == .loaded([old]))
    }
}

/// Where items are kept.
@MainActor
private final class FakeItemStore {
    var isOffline = false
    private var items: [Item]

    init(items: [Item]) { self.items = items }

    func fetch() async throws -> [Item] {
        if isOffline { throw URLError(.notConnectedToInternet) }
        return items
    }

    func save(_ batch: BatchToSave, _ new: [Item], progress: (Int, Int) -> Void) async throws {
        if isOffline { throw URLError(.notConnectedToInternet) }
        items = new + items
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

extension ItemCollection {
    /// Saves items that have no photos to send.
    fileprivate func save(_ items: [Item]) async throws {
        try await save(BatchToSave(id: UUID(), items: []), items) { _, _ in }
    }
}
