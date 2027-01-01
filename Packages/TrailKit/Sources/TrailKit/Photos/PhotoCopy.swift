import Foundation

#if !os(watchOS)
    import CoreGraphics
    import ImageIO
    import UniformTypeIdentifiers

    /// The app's own copy of a photo: smaller, upright, and drawn anew, so that nothing hidden in the original comes along.
    public struct PhotoCopy: Sendable {
        /// The longer side is never longer than this, pixels.
        public static let longest = 2048
        private static let quality = 0.82

        public enum Problem: Error { case isNoPicture }

        public var facts: PhotoFacts
        /// A JPEG of the picture alone.
        public var picture: Data

        /// Reads the original only as large as it is needed, which takes a moment, so not for the main thread.
        ///
        /// - Parameter zone: For a photo that doesn't say in which time zone its time is.
        public init(of original: URL, zone: TimeZone = .current) throws {
            (facts, picture) = try autoreleasepool {
                guard let source = Self.source(original) else { throw Problem.isNoPicture }
                let index = CGImageSourceGetPrimaryImageIndex(source)
                let all = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any] ?? [:]
                let facts = PhotoFacts(
                    exif: all[kCGImagePropertyExifDictionary] as? [String: Any] ?? [:],
                    gps: all[kCGImagePropertyGPSDictionary] as? [String: Any] ?? [:], zone: zone)
                guard let small = Self.image(source, index, longest: Self.longest), let plain = Self.drawn(small)
                else { throw Problem.isNoPicture }
                return (facts, try Self.jpeg(plain))
            }
        }

        /// A picture of a file for the screen, upright and no larger than this, pixels.
        public static func image(at file: URL, longest: Int) -> CGImage? {
            autoreleasepool { source(file).flatMap { image($0, 0, longest: longest) } }
        }

        private static func source(_ file: URL) -> CGImageSource? {
            CGImageSourceCreateWithURL(file as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary)
        }

        private static func image(_ source: CGImageSource, _ index: Int, longest: Int) -> CGImage? {
            let options: [CFString: Any] = [
                // The one that is in the file can be small, or from before the photo was edited.
                kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: longest,
                kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceShouldCacheImmediately: true,
            ]
            return CGImageSourceCreateThumbnailAtIndex(source, index, options as CFDictionary)
        }

        /// In the colors that every device takes for granted, so that the file needs no profile. That could name the camera.
        private static func drawn(_ image: CGImage) -> CGImage? {
            guard let colors = CGColorSpace(name: CGColorSpace.sRGB),
                let context = CGContext(
                    data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                    space: colors, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
            else { return nil }
            let all = CGRect(x: 0, y: 0, width: image.width, height: image.height)
            // Under what can be seen through.
            context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
            context.fill(all)
            context.draw(image, in: all)
            return context.makeImage()
        }

        private static func jpeg(_ image: CGImage) throws -> Data {
            let data = NSMutableData()
            guard let file = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else {
                throw Problem.isNoPicture
            }
            CGImageDestinationAddImage(
                file, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
            guard CGImageDestinationFinalize(file) else { throw Problem.isNoPicture }
            return try PlainJPEG.picture(in: data as Data)
        }
    }
#endif

/// Takes everything out of a JPEG that isn't needed to draw the picture. ImageIO writes some of its own, and nobody promises that it
/// will never be more.
enum PlainJPEG {
    struct Broken: Error {}

    static func picture(in file: Data) throws -> Data {
        let bytes = [UInt8](file)
        guard bytes.count > 4, bytes[0] == 0xFF, bytes[1] == 0xD8 else { throw Broken() }
        var (plain, at) = (Data([0xFF, 0xD8]), 2)
        plain.reserveCapacity(bytes.count)
        while at + 3 < bytes.count {
            guard bytes[at] == 0xFF else { throw Broken() }
            let kind = bytes[at + 1]
            var end = at + 2 + Int(bytes[at + 2]) << 8 + Int(bytes[at + 3])
            guard end <= bytes.count else { throw Broken() }
            if kind == 0xDA {
                // The picture itself, up to the next marker. In it FF comes with a 0 or is a mark to begin anew at.
                while end + 1 < bytes.count,
                    bytes[end] != 0xFF || bytes[end + 1] == 0 || (0xD0...0xD7).contains(bytes[end + 1])
                {
                    end += 1
                }
            }
            // APP0 to APP15 are for whatever somebody wants to say, and FE for words.
            if !(0xE0...0xEF).contains(kind), kind != 0xFE { plain.append(contentsOf: bytes[at..<end]) }
            at = end
            if kind == 0xDA, at + 1 < bytes.count, bytes[at + 1] == 0xD9 {
                // What comes after the end, such as a second picture, stays out.
                return plain + [0xFF, 0xD9]
            }
        }
        throw Broken()
    }
}
