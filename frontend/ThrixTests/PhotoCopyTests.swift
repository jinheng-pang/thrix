import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import Thrix

struct PhotoCopyTests {
    @Test func isAJPEG() throws {
        let photo = try TestPhotos.file(width: 800, height: 600, type: .png)

        let copy = TestPhotos.Inside(try PhotoCopy.full.jpeg(of: photo))

        #expect(copy.type == UTType.jpeg.identifier)
    }

    @Test func isAtMost3000PixelsOnItsLongSide() throws {
        let photo = try TestPhotos.file(width: 4000, height: 3000)

        let copy = TestPhotos.Inside(try PhotoCopy.full.jpeg(of: photo))

        #expect(copy.width == 3000)
        #expect(copy.height == 2250)
    }

    @Test func smallCopyIs1200PixelsOnItsLongSide() throws {
        let photo = try TestPhotos.file(width: 3000, height: 4000)

        let copy = TestPhotos.Inside(try PhotoCopy.small.jpeg(of: photo))

        #expect(copy.width == 900)
        #expect(copy.height == 1200)
    }

    @Test func leavesASmallerPhotoItsSize() throws {
        let photo = try TestPhotos.file(width: 800, height: 600)

        let full = TestPhotos.Inside(try PhotoCopy.full.jpeg(of: photo))
        let small = TestPhotos.Inside(try PhotoCopy.small.jpeg(of: photo))

        #expect(full.width == 800 && full.height == 600)
        #expect(small.width == 800 && small.height == 600)
    }

    @Test func isTheRightWayUp() throws {
        // Taken holding the phone upright: stored on its side, with a tag to turn it.
        let photo = try TestPhotos.file(width: 400, height: 300, orientation: 6)

        let jpeg = try PhotoCopy.full.jpeg(of: photo)
        let copy = TestPhotos.Inside(jpeg)

        #expect(copy.width == 300 && copy.height == 400)
        // Turned a quarter clockwise, the stored left half (red) is on top.
        #expect(TestPhotos.colour(in: jpeg, x: 150, y: 50).isNear(red: 255, green: 0, blue: 0))
        #expect(TestPhotos.colour(in: jpeg, x: 150, y: 350).isNear(red: 0, green: 0, blue: 255))
        // Nothing left to say it should be turned again.
        #expect(copy.properties[kCGImagePropertyOrientation] as? Int ?? 1 == 1)
    }

    @Test func hasNoLocationOrOtherHiddenDetails() throws {
        let photo = try TestPhotos.file(width: 800, height: 600)

        let copy = TestPhotos.Inside(try PhotoCopy.full.jpeg(of: photo))

        #expect(copy.dictionary(kCGImagePropertyGPSDictionary) == nil)
        #expect(copy.dictionary(kCGImagePropertyExifDictionary)?[kCGImagePropertyExifDateTimeOriginal] == nil)
        #expect(copy.dictionary(kCGImagePropertyTIFFDictionary)?[kCGImagePropertyTIFFMake] == nil)
        #expect(copy.dictionary(kCGImagePropertyTIFFDictionary)?[kCGImagePropertyTIFFModel] == nil)
    }

    @Test func fitsUnderTheBackendsLimitEvenAtItsBusiest() throws {
        // Noise is the hardest thing there is for JPEG to make small.
        let photo = try TestPhotos.noise(size: 3000)

        let jpeg = try PhotoCopy.full.jpeg(of: photo)

        // The most S3 takes for one photo (backend/src/items/photos.ts).
        #expect(jpeg.count <= 10 * 1024 * 1024)
    }
}
