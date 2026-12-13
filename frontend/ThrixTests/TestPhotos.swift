import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
@testable import Thrix

/// Real photo files to test with, and ways to look inside them.
enum TestPhotos {
    /// A photo as a phone saves it: red on its left half and blue on its right as stored,
    /// with where, when and on what it was taken. `orientation` is the EXIF tag that says
    /// how to turn it to show it the right way up, such as 6 for a quarter turn clockwise.
    static func file(
        width: Int, height: Int, orientation: Int = 1, type: UTType = .jpeg
    ) throws -> PhotoFile {
        let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width / 2, height: height))
        context.setFillColor(red: 0, green: 0, blue: 1, alpha: 1)
        context.fill(CGRect(x: width / 2, y: 0, width: width - width / 2, height: height))

        let properties: [CFString: Any] = [
            kCGImagePropertyOrientation: orientation,
            kCGImagePropertyGPSDictionary: [
                kCGImagePropertyGPSLatitude: 33.86, kCGImagePropertyGPSLatitudeRef: "S",
                kCGImagePropertyGPSLongitude: 151.21, kCGImagePropertyGPSLongitudeRef: "E",
            ],
            kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: "2026:12:13 10:30:00"],
            kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFMake: "Apple", kCGImagePropertyTIFFModel: "iPhone"],
        ]
        return try PhotoFile(encode(context.makeImage()!, as: type, properties: properties))
    }

    /// A photo of random noise, which JPEG can't make small.
    static func noise(size: Int) throws -> PhotoFile {
        let context = CGContext(
            data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        // The context owns its pixels, so they stay put while it's used.
        arc4random_buf(context.data!, size * size * 4)
        return try PhotoFile(encode(context.makeImage()!, as: .png, properties: [:]))
    }

    private static func encode(
        _ image: CGImage, as type: UTType, properties: [CFString: Any]
    ) -> Data {
        let data = NSMutableData()
        let destination = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        CGImageDestinationFinalize(destination)
        return data as Data
    }

    // MARK: Looking inside

    /// What a photo file says about itself.
    struct Inside {
        let type: String?
        let width: Int
        let height: Int
        let properties: [CFString: Any]

        init(_ data: Data) {
            let source = CGImageSourceCreateWithData(data as CFData, nil)!
            type = CGImageSourceGetType(source) as String?
            properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] ?? [:]
            width = properties[kCGImagePropertyPixelWidth] as? Int ?? 0
            height = properties[kCGImagePropertyPixelHeight] as? Int ?? 0
        }

        func dictionary(_ key: CFString) -> [CFString: Any]? {
            properties[key] as? [CFString: Any]
        }
    }

    /// Red, green and blue, from 0 to 255.
    struct Colour: CustomStringConvertible {
        let red, green, blue: Int

        /// JPEG shifts colours a little, such as 255 to 254.
        func isNear(red: Int, green: Int, blue: Int) -> Bool {
            [self.red - red, self.green - green, self.blue - blue].allSatisfy { abs($0) <= 8 }
        }

        var description: String { "(\(red), \(green), \(blue))" }
    }

    /// The colour at a point, measured from the top left.
    static func colour(in data: Data, x: Int, y: Int) -> Colour {
        let source = CGImageSourceCreateWithData(data as CFData, nil)!
        let image = CGImageSourceCreateImageAtIndex(source, 0, nil)!
        let context = CGContext(
            data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        // Moves the image so that the point lands on the one pixel drawn.
        context.draw(
            image,
            in: CGRect(x: -x, y: y - image.height + 1, width: image.width, height: image.height))
        let pixel = context.data!.assumingMemoryBound(to: UInt8.self)
        return Colour(red: Int(pixel[0]), green: Int(pixel[1]), blue: Int(pixel[2]))
    }
}
