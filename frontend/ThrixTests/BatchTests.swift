import PhotosUI
import SwiftUI
import Testing
import UIKit
@testable import Thrix

@MainActor
struct BatchTests {
    private let library = FakeLibrary()
    private let batch: Batch

    init() {
        batch = Batch(
            loadPick: library.load, checkPhoto: FakePhotoCheck().check, saveItems: { _, _, _ in })
    }

    @Test func photosStayInTheOrderTheyWerePicked() {
        batch.picks = [.jacket]
        batch.picks = [.jacket, .shoes]

        #expect(batch.photos.map(\.pick) == [.jacket, .shoes])
        #expect(batch.picks == [.jacket, .shoes])
    }

    @Test func tappingAPickedPhotoAgainTakesItOut() {
        batch.picks = [.jacket, .shoes, .hat]
        batch.picks = [.jacket, .hat]

        #expect(batch.photos.map(\.pick) == [.jacket, .hat])
    }

    @Test func removingAPhotoAlsoDeselectsIt() {
        batch.picks = [.jacket, .shoes, .hat]
        batch.remove(batch.photos[1].id)

        #expect(batch.picks == [.jacket, .hat])
    }

    @Test func cameraShotsJoinPickedPhotos() {
        batch.picks = [.jacket]
        batch.addShot(.sample)
        // Apple's grid only knows about its own photos.
        batch.picks = [.jacket, .shoes]

        #expect(batch.photos.map(\.pick) == [.jacket, nil, .shoes])
        #expect(batch.picks == [.jacket, .shoes])
    }

    @Test func holdsTenPhotosAtMost() {
        batch.picks = [.jacket, .shoes]
        for _ in 0..<7 { batch.addShot(.sample) }
        #expect(!batch.isFull)
        #expect(batch.mostPicks == 3)

        batch.picks = [.jacket, .shoes, .hat]
        #expect(batch.isFull)

        batch.addShot(.sample)
        batch.picks = [.jacket, .shoes, .hat, .scarf]
        #expect(batch.photos.count == 10)
        #expect(batch.picks == [.jacket, .shoes, .hat])
    }

    @Test func canContinueOnceEveryPhotoIsReady() async {
        #expect(!batch.canContinue)

        batch.addShot(.sample)
        #expect(batch.canContinue)

        batch.picks = [.jacket, .shoes]
        await library.finishLoading(.jacket)
        #expect(!batch.canContinue)

        await library.finishLoading(.shoes)
        #expect(batch.canContinue)
    }

    @Test func aPhotoThatFailsToLoadCanBeTriedAgain() async {
        batch.picks = [.jacket]
        await library.failLoading(.jacket)
        #expect(batch.photos[0].state == .failed)
        #expect(batch.hasFailed)
        #expect(!batch.canContinue)

        batch.tap(batch.photos[0].id)
        #expect(batch.photos[0].state == .loading)
        #expect(!batch.hasFailed)

        await library.finishLoading(.jacket)
        #expect(batch.canContinue)
    }

    @Test func removingAFailedPhotoUnblocksTheRest() async {
        batch.picks = [.jacket, .shoes]
        await library.finishLoading(.jacket)
        await library.failLoading(.shoes)

        batch.remove(batch.photos[1].id)

        #expect(batch.canContinue)
    }

    @Test func pickingAPhotoAgainLoadsItAgain() async {
        batch.picks = [.jacket]
        batch.picks = []
        batch.picks = [.jacket]

        // The first try ends after its photo was taken out.
        await library.failLoading(.jacket)
        #expect(batch.photos.map(\.state) == [.loading])

        await library.finishLoading(.jacket)
        #expect(batch.canContinue)
    }

    @Test func previewsTheLatestPhoto() {
        #expect(batch.previewed == nil)

        batch.picks = [.jacket, .shoes]
        #expect(batch.previewed?.pick == .shoes)

        batch.addShot(.sample)
        #expect(batch.previewed?.id == batch.photos.last?.id)
    }

    @Test func tappingAPhotoPreviewsIt() {
        batch.picks = [.jacket, .shoes]
        batch.tap(batch.photos[0].id)

        #expect(batch.previewed?.pick == .jacket)
    }

    @Test func removingThePreviewedPhotoPreviewsTheLastOneLeft() {
        batch.picks = [.jacket, .shoes, .hat]
        batch.tap(batch.photos[0].id)

        batch.remove(batch.photos[0].id)
        #expect(batch.previewed?.pick == .hat)

        // Taking out a different photo leaves the preview alone.
        batch.tap(batch.photos[0].id)
        batch.picks = [.shoes]
        #expect(batch.previewed?.pick == .shoes)

        batch.picks = []
        #expect(batch.previewed == nil)
    }

    @Test func onlyCameraShotsWouldBeLostForGood() {
        batch.picks = [.jacket]
        #expect(!batch.hasShots)

        batch.addShot(.sample)
        #expect(batch.hasShots)

        batch.remove(batch.photos[1].id)
        #expect(!batch.hasShots)
    }
}

/// Real photo files, going all the way through a batch.
@MainActor
struct BatchPhotoFileTests {
    private let library = FakeLibrary()
    private let batch: Batch

    init() {
        batch = Batch(
            loadPick: library.load, checkPhoto: FakePhotoCheck().check, saveItems: { _, _, _ in })
        batch.picks = [.jacket]
    }

    /// A photo as a phone would save it, 4000 by 3000 before any turning.
    private func photoFile(turned: UIImage.Orientation) throws -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let photo = UIGraphicsImageRenderer(
            size: CGSize(width: 4000, height: 3000), format: format
        ).image { $0.fill(CGRect(x: 0, y: 0, width: 4000, height: 3000)) }
        let pixels = try #require(photo.cgImage)
        let file = UIImage(cgImage: pixels, scale: 1, orientation: turned)
            .jpegData(compressionQuality: 0.5)
        return try #require(file)
    }

    private func loaded() throws -> LoadedPhoto {
        guard case .ready(let photo) = batch.photos[0].state else {
            throw NotReady()
        }
        return photo
    }

    private struct NotReady: Error {}

    @Test func keepsTheOriginalAndShowsASmallerCopy() async throws {
        let file = try photoFile(turned: .up)
        await library.finishLoading(.jacket, file: file)

        #expect(try Data(contentsOf: loaded().original.url) == file)
        #expect(try loaded().preview.size == CGSize(width: 1600, height: 1200))
    }

    @Test func extraPhotosShowAnEvenSmallerCopy() async throws {
        let file = try photoFile(turned: .right)
        await library.finishLoading(.jacket, file: file)
        batch.items[0].extraPicks = [.hat]
        await library.finishLoading(.hat, file: file)
        batch.items[0].addExtraShot(try LoadedPhoto(file))

        for extra in batch.items[0].extraPhotos {
            let photo = try #require(extra.loaded)
            #expect(photo.preview.size == CGSize(width: 300, height: 400))
            #expect(try Data(contentsOf: photo.original.url) == file)
        }
    }

    @Test func originalsAreDeletedWithTheBatch() async throws {
        let library = FakeLibrary()
        var batch: Batch? = Batch(
            loadPick: library.load, checkPhoto: FakePhotoCheck().check, saveItems: { _, _, _ in })
        batch?.picks = [.jacket]
        await library.finishLoading(.jacket, file: try photoFile(turned: .up))
        let original = try #require(batch?.photos[0].loaded?.original.url)
        #expect(FileManager.default.fileExists(atPath: original.path))

        batch = nil

        #expect(!FileManager.default.fileExists(atPath: original.path))
    }

    @Test func showsAPhotoTakenUprightTheRightWayUp() async throws {
        await library.finishLoading(.jacket, file: try photoFile(turned: .right))

        #expect(try loaded().preview.size == CGSize(width: 1200, height: 1600))
    }

    @Test func aFileThatIsntAPhotoFails() async {
        await library.finishLoading(.jacket, file: Data("not a photo".utf8))

        #expect(batch.photos[0].state == .failed)
        #expect(!batch.canContinue)
    }
}
