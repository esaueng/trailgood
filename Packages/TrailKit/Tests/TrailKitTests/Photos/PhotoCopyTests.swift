import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers

@testable import TrailKit

/// The app's own copy has the picture and nothing else.
struct PhotoCopyTests {
    private let folder: URL

    init() throws { folder = try temporaryFolder() }

    /// Red on the left and blue on the right, as the sensor sees it.
    private func draw(_ width: Int, _ height: Int, colors: CFString = CGColorSpace.displayP3) throws -> CGImage {
        let context = try #require(
            CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpace(name: colors)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(red: 0.9, green: 0.1, blue: 0.1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width / 2, height: height))
        context.setFillColor(red: 0.1, green: 0.1, blue: 0.9, alpha: 1)
        context.fill(CGRect(x: width / 2, y: 0, width: width - width / 2, height: height))
        return try #require(context.makeImage())
    }

    /// All that a camera could hide in it.
    private static var hidden: [CFString: Any] {
        [
            kCGImagePropertyOrientation: 6,
            kCGImagePropertyExifDictionary: [
                "DateTimeOriginal": "2026:12:20 09:41:12", "OffsetTimeOriginal": "-05:00", "LensModel": "Secretlens",
                "UserComment": "Secretcomment", "BodySerialNumber": "Secretnumber",
            ],
            kCGImagePropertyGPSDictionary: [
                "Latitude": 45.1, "LatitudeRef": "N", "Longitude": 83.5, "LongitudeRef": "W", "HPositioningError": 5,
            ],
            kCGImagePropertyTIFFDictionary: ["Make": "Secretmaker", "Model": "Secretmodel", "Artist": "Secretname"],
            kCGImagePropertyIPTCDictionary: ["City": "Secretcity", "Keywords": ["Secretword"]],
            kCGImagePropertyMakerAppleDictionary: ["17": "Secretcontent"],
        ]
    }

    private func file(
        _ type: UTType, _ width: Int = 3000, _ height: Int = 2000, pictures: Int = 1,
        _ properties: [CFString: Any] = hidden
    ) throws -> URL {
        let url = folder.appending(path: "\(UUID()).\(type.preferredFilenameExtension ?? "")")
        let file = try #require(
            CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, pictures, nil))
        for _ in 0..<pictures {
            var all = properties
            all[kCGImageDestinationEmbedThumbnail] = true
            CGImageDestinationAddImage(file, try draw(width, height), all as CFDictionary)
        }
        #expect(CGImageDestinationFinalize(file))
        return url
    }

    /// The markers of a JPEG, and how long each part is.
    private func markers(_ data: Data) -> [UInt8] {
        let bytes = [UInt8](data)
        var (found, at): ([UInt8], Int) = ([], 2)
        while at + 3 < bytes.count, bytes[at] == 0xFF {
            found.append(bytes[at + 1])
            if bytes[at + 1] == 0xDA { break }
            at += 2 + Int(bytes[at + 2]) << 8 + Int(bytes[at + 3])
        }
        return found
    }

    @Test(arguments: [UTType.jpeg, .heic])
    func hasNothingOfWhatTheOriginalHides(_ type: UTType) throws {
        let original = try file(type)
        // Else the test would prove nothing.
        let before = try Data(contentsOf: original)
        #expect(before.range(of: Data("Secretmodel".utf8)) != nil && before.range(of: Data("Exif".utf8)) != nil)
        let copy = try PhotoCopy(of: original)
        #expect(copy.facts.takenAt == Date(timestamp: "2026-12-20T14:41:12Z")!.timeIntervalSince1970)
        #expect(copy.facts.place == Coordinate(latitude: 45.1, longitude: -83.5) && copy.facts.error == 5)

        for word in ["Secret", "Exif", "http", "ICC", "Photoshop", "MPF", "JFIF", "2026", "Apple", "xmp", "bplist"] {
            #expect(copy.picture.range(of: Data(word.utf8)) == nil, "\(word)")
        }
        // Tables, the size and the picture, and not one part for anything else.
        #expect(Set(markers(copy.picture)).isSubset(of: [0xDB, 0xC0, 0xC1, 0xC2, 0xC4, 0xDD, 0xDA]))
        #expect(copy.picture.suffix(2) == Data([0xFF, 0xD9]))
        let source = try #require(CGImageSourceCreateWithData(copy.picture as CFData, nil))
        #expect(CGImageSourceGetCount(source) == 1)
        let read = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] ?? [:]
        for part in [
            kCGImagePropertyGPSDictionary, kCGImagePropertyIPTCDictionary, kCGImagePropertyMakerAppleDictionary,
            kCGImagePropertyOrientation, kCGImagePropertyExifDictionary, kCGImagePropertyTIFFDictionary,
        ] { #expect(read[part] == nil, "\(part)") }
        for kind in [
            kCGImageAuxiliaryDataTypeHDRGainMap, kCGImageAuxiliaryDataTypeDepth, kCGImageAuxiliaryDataTypeDisparity,
        ] { #expect(CGImageSourceCopyAuxiliaryDataInfoAtIndex(source, 0, kind) == nil) }
    }

    @Test func isSmallerAndUpright() throws {
        let copy = try PhotoCopy(of: try file(.jpeg))
        let url = folder.appending(path: "copy.jpg")
        try copy.picture.write(to: url)
        // Turned to the right: what was on the left is on top.
        let image = try #require(PhotoCopy.image(at: url, longest: 4000))
        #expect(image.height == 2048 && abs(image.width - 1365) <= 1)
        let (top, bottom) = (try color(image, 0.5, 0.1), try color(image, 0.5, 0.9))
        #expect(top.red > 200 && top.blue < 60 && bottom.blue > 200 && bottom.red < 60, "\(top), \(bottom)")
        #expect(PhotoCopy.image(at: url, longest: 120)?.height == 120)
        // A small one doesn't grow.
        try PhotoCopy(of: try file(.png, 300, 200, [:])).picture.write(to: url)
        #expect(PhotoCopy.image(at: url, longest: 4000)?.width == 300)
    }

    private func color(_ image: CGImage, _ x: Double, _ y: Double) throws -> (red: Int, blue: Int) {
        var pixel = [UInt8](repeating: 0, count: 4)
        let context = try #require(
            CGContext(
                data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let (width, height) = (Double(image.width), Double(image.height))
        context.draw(image, in: CGRect(x: -x * width, y: -(1 - y) * height, width: width, height: height))
        return (Int(pixel[0]), Int(pixel[2]))
    }

    @Test func onlyTheFirstPictureOfSeveralIsTaken() throws {
        let copy = try PhotoCopy(of: try file(.heic, 400, 300, pictures: 2))
        let source = try #require(CGImageSourceCreateWithData(copy.picture as CFData, nil))
        #expect(CGImageSourceGetCount(source) == 1)
    }

    @Test func whatIsNoPictureIsRefused() throws {
        let url = folder.appending(path: "words.jpg")
        try Data("No picture".utf8).write(to: url)
        #expect(throws: PhotoCopy.Problem.self) { try PhotoCopy(of: url) }
        #expect(throws: PhotoCopy.Problem.self) { try PhotoCopy(of: folder.appending(path: "missing.jpg")) }
    }

    /// Whatever a newer iOS may write into it one day, and whatever lies behind its end.
    @Test func partsForOtherThingsAndWhatComesAfterTheEndAreLeftOut() throws {
        let plain = try PhotoCopy(of: try file(.jpeg, 200, 100)).picture
        let secret = Array("Secret".utf8)
        func part(_ kind: UInt8) -> [UInt8] { [0xFF, kind, 0, UInt8(secret.count + 2)] + secret }
        var full = Data(plain.prefix(2))
        for kind in [0xE0, 0xE1, 0xE2, 0xED, 0xEF, 0xFE] as [UInt8] { full += part(kind) }
        full += plain.dropFirst(2) + plain + secret
        #expect(try PlainJPEG.picture(in: full) == plain)
        #expect(throws: PlainJPEG.Broken.self) { try PlainJPEG.picture(in: plain.dropLast(2)) }
        #expect(throws: PlainJPEG.Broken.self) { try PlainJPEG.picture(in: Data("No picture".utf8)) }
    }
}
