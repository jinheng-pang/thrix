import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import Thrix

struct PhotoCopyTests {
    @Test(arguments: [UTType.png, .heic])
    func isAJPEG(from type: UTType) throws {
        let photo = try TestPhotos.file(width: 800, height: 600, type: type)

        let copy = TestPhotos.Inside(try PhotoCopy.full.jpeg(of: photo))

        #expect(copy.type == UTType.jpeg.identifier)
        #expect(copy.width == 800 && copy.height == 600)
    }

    @Test func isAtMost3000PixelsOnItsLongSide() throws {
        let photo = try TestPhotos.file(width: 4000, height: 3000)

        let copy = TestPhotos.Inside(try PhotoCopy.full.jpeg(of: photo))

        #expect(copy.width == 3000)
        #expect(copy.height == 2250)
    }

    @Test func smallCopyIs1200PixelsOnItsShortSide() throws {
        // So it fills a whole column of the grid without being stretched.
        let upright = try TestPhotos.file(width: 3000, height: 4000)
        let wide = try TestPhotos.file(width: 4000, height: 3000)

        let uprightCopy = TestPhotos.Inside(try PhotoCopy.small.jpeg(of: upright))
        let wideCopy = TestPhotos.Inside(try PhotoCopy.small.jpeg(of: wide))

        #expect(uprightCopy.width == 1200 && uprightCopy.height == 1600)
        #expect(wideCopy.width == 1600 && wideCopy.height == 1200)
    }

    @Test func smallCopyOfAPanoramaIsNoBiggerThanTheFullOne() throws {
        let panorama = try TestPhotos.file(width: 8000, height: 2000)

        let copy = TestPhotos.Inside(try PhotoCopy.small.jpeg(of: panorama))

        #expect(copy.width == 3000 && copy.height == 750)
    }

    @Test func leavesASmallerPhotoItsSize() throws {
        let photo = try TestPhotos.file(width: 800, height: 600)

        let full = TestPhotos.Inside(try PhotoCopy.full.jpeg(of: photo))
        let small = TestPhotos.Inside(try PhotoCopy.small.jpeg(of: photo))

        #expect(full.width == 800 && full.height == 600)
        #expect(small.width == 800 && small.height == 600)
    }

    @Test(arguments: [PhotoCopy.full, .small])
    func isTheRightWayUp(_ size: PhotoCopy) throws {
        // Taken holding the phone upright: stored on its side, with a tag to turn it.
        let photo = try TestPhotos.file(width: 400, height: 300, orientation: 6)

        let jpeg = try size.jpeg(of: photo)
        let copy = TestPhotos.Inside(jpeg)

        #expect(copy.width == 300 && copy.height == 400)
        // Turned a quarter clockwise, the stored left half (red) is on top.
        #expect(TestPhotos.colour(in: jpeg, x: 150, y: 50).isNear(red: 255, green: 0, blue: 0))
        #expect(TestPhotos.colour(in: jpeg, x: 150, y: 350).isNear(red: 0, green: 0, blue: 255))
        // Nothing left to say it should be turned again.
        #expect(copy.properties[kCGImagePropertyOrientation] as? Int ?? 1 == 1)
    }

    @Test(arguments: [PhotoCopy.full, .small])
    func hasNoLocationOrOtherHiddenDetails(_ size: PhotoCopy) throws {
        let photo = try TestPhotos.file(width: 800, height: 600)
        let taken = TestPhotos.Inside(try Data(contentsOf: photo.url))
        try #require(taken.dictionary(kCGImagePropertyGPSDictionary) != nil)
        try #require(taken.dictionary(kCGImagePropertyTIFFDictionary)?[kCGImagePropertyTIFFMake] != nil)
        try #require(
            taken.dictionary(kCGImagePropertyExifDictionary)?[kCGImagePropertyExifDateTimeOriginal] != nil)

        let copy = TestPhotos.Inside(try size.jpeg(of: photo))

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
