#if !os(watchOS)
    import CoreGraphics
    import Foundation
    import ImageIO
    import UniformTypeIdentifiers

    /// The picture that goes to other hikers: small, upright, in usual colors, drawn anew, with the blurred parts gone for good and nothing
    /// hidden in it. share/README.md, "A photo", says what it has to be. The hiker sees exactly these bytes before they go.
    public struct ReadyPhoto: Sendable, Hashable {
        /// The longer side, pixels.
        public static let longest = 1600
        public static let heaviest = 1_000_000
        /// The service makes it smaller until it is light enough for the check, down to 600 pixels on the longer side, and takes none
        /// with fewer than 200 on the shorter one (share/photos/redraw.js and picture.js). So it has to have those also then.
        static let shortest = 200
        static let narrowest = 1.0 / 3
        private static let qualities = [0.82, 0.7, 0.55, 0.4]

        public enum Problem: Error, Hashable { case isNoPicture, isTooSmall }

        /// A JPEG of the picture alone.
        public let picture: Data

        /// It takes a moment, so not for the main thread.
        ///
        /// - Parameter image: Upright, as `PhotoCopy` gives it.
        public init(_ image: CGImage, blurs: [PhotoBlur], heaviest: Int = ReadyPhoto.heaviest) throws {
            let (long, short) = (max(image.width, image.height), min(image.width, image.height))
            guard short >= Self.shortest, Double(short) >= Double(long) * Self.narrowest else {
                throw Problem.isTooSmall
            }
            var longest = Self.longest
            while longest >= Self.shortest {
                let found = try autoreleasepool { () -> Data? in
                    guard var pixels = Pixels(image, longest: longest) else { throw Problem.isNoPicture }
                    // At the size it goes in, so that nothing is made smaller after that and no edge of what was there gets in.
                    for blur in blurs { pixels.blur(blur.box) }
                    guard let drawn = pixels.image else { throw Problem.isNoPicture }
                    for quality in Self.qualities {
                        let data = try Self.jpeg(drawn, quality)
                        if data.count <= heaviest { return data }
                    }
                    return nil
                }
                if let found {
                    picture = found
                    return
                }
                longest = longest * 4 / 5
            }
            throw Problem.isNoPicture
        }

        /// The hiker's own copy, with this blurred.
        public init(of file: URL, blurs: [PhotoBlur]) throws {
            guard let image = PhotoCopy.image(at: file, longest: PhotoCopy.longest) else { throw Problem.isNoPicture }
            try self.init(image, blurs: blurs)
        }

        /// For a list, pixels on the longer side.
        static let small = 420

        /// A small one of what goes, so that the hiker knows later which it was.
        public var small: Data? {
            guard let source = CGImageSourceCreateWithData(picture as CFData, nil),
                let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
                let drawn = Pixels(image, longest: Self.small)?.image
            else { return nil }
            return try? Self.jpeg(drawn, 0.7)
        }

        private static func jpeg(_ image: CGImage, _ quality: Double) throws -> Data {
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
