import CoreGraphics
import CoreText
import Foundation
import ImageIO
import Testing

@testable import TrailKit

/// What others get of a photo: small, plain, and with the blurred parts gone for good. All pictures are drawn here.
struct ReadyPhotoTests {
    private func context(_ width: Int, _ height: Int, _ colors: CFString = CGColorSpace.displayP3) throws -> CGContext {
        try #require(
            CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpace(name: colors)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    }

    private func plain(_ width: Int, _ height: Int) throws -> CGImage {
        let context = try context(width, height)
        context.setFillColor(red: 0.2, green: 0.6, blue: 0.3, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return try #require(context.makeImage())
    }

    /// As heavy as a picture can be: no point is like the one next to it.
    private func noise(_ width: Int, _ height: Int, seed: UInt64 = 1) throws -> CGImage {
        let context = try context(width, height, CGColorSpace.sRGB)
        let data = try #require(context.data).assumingMemoryBound(to: UInt8.self)
        var value = seed
        for index in 0..<context.bytesPerRow * height {
            value = value &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            data[index] = index % 4 == 3 ? 255 : UInt8(value >> 56)
        }
        return try #require(context.makeImage())
    }

    private func read(_ data: Data) throws -> Pixels {
        let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
        #expect(CGImageSourceGetCount(source) == 1)
        let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        return try #require(Pixels(image, longest: 10_000))
    }

    /// Everything in the file, by its markers.
    private func markers(_ data: Data) -> Set<UInt8> {
        let bytes = [UInt8](data)
        var (found, at): (Set<UInt8>, Int) = ([], 2)
        while at + 3 < bytes.count, bytes[at] == 0xFF {
            found.insert(bytes[at + 1])
            if bytes[at + 1] == 0xDA { break }
            at += 2 + Int(bytes[at + 2]) << 8 + Int(bytes[at + 3])
        }
        return found
    }

    @Test(arguments: [(2048, 1365, 1600, 1066), (1365, 2048, 1066, 1600), (900, 700, 900, 700)])
    func isSmallAndPlain(_ size: (Int, Int, Int, Int)) throws {
        let ready = try ReadyPhoto(plain(size.0, size.1), blurs: [PhotoBlur(CGRect(x: 0, y: 0, width: 1, height: 1))])
        let pixels = try read(ready.picture)
        #expect(abs(pixels.width - size.2) <= 1 && abs(pixels.height - size.3) <= 1)
        #expect(markers(ready.picture).isSubset(of: [0xDB, 0xC0, 0xC2, 0xC4, 0xDD, 0xDA]))
        #expect(ready.picture.prefix(3) == Data([0xFF, 0xD8, 0xFF]) && ready.picture.suffix(2) == Data([0xFF, 0xD9]))
        for word in ["Exif", "ICC", "http", "JFIF", "Apple", "Display P3"] {
            #expect(ready.picture.range(of: Data(word.utf8)) == nil, "\(word)")
        }
        let small = try read(try #require(ready.small))
        #expect(max(small.width, small.height) == 420)
    }

    @Test func isNeverTooHeavy() throws {
        let image = try noise(2048, 2048)
        let ready = try ReadyPhoto(image, blurs: [])
        #expect(ready.picture.count <= 1_000_000)
        // Smaller, when that isn't enough.
        let light = try ReadyPhoto(image, blurs: [], heaviest: 60_000)
        #expect(light.picture.count <= 60_000)
        #expect(try read(light.picture).width < 1600)
    }

    /// The service would make them so small that it refuses them, for a reason that says nothing to the hiker.
    @Test(arguments: [(1600, 500), (500, 1600), (190, 190)])
    func aSliverIsTooSmall(_ size: (Int, Int)) throws {
        #expect(throws: ReadyPhoto.Problem.isTooSmall) { try ReadyPhoto(plain(size.0, size.1), blurs: []) }
    }

    /// Two pictures that have nothing in common but the mean color of each part look the same once they are blurred. So nobody can tell
    /// from what is left which of them it was.
    @Test func whatIsBlurredIsGone() throws {
        let whole = CGRect(x: 0, y: 0, width: 1, height: 1)
        var one = try #require(Pixels(noise(400, 400, seed: 1), longest: 400))
        var other = try #require(Pixels(noise(400, 400, seed: 99), longest: 400))
        #expect(one.bytes != other.bytes)
        one.blur(whole)
        other.blur(whole)
        #expect(one.bytes == other.bytes)
    }

    /// At most 16 colors, from which all of it is drawn. Letters are unreadable, as each color is from several of them.
    @Test func onlyAFewColorsAreLeft() throws {
        var pixels = try #require(Pixels(noise(800, 600), longest: 800))
        let before = pixels.bytes
        let box = CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5)
        pixels.blur(box)
        // From the edge to the middle of the first color there is nothing but that color.
        let first: [UInt8] = (0..<30).map { (step: Int) -> UInt8 in
            let at = (150 + step) * 800 + 200 + step
            return pixels.bytes[at * 4]
        }
        #expect(Set(first).count <= 2)
        // Beside it nothing has changed.
        for y in 0..<600 {
            for x in 0..<800 where !(200..<600).contains(x) || !(150..<450).contains(y) {
                let at = (y * 800 + x) * 4
                guard pixels.bytes[at] == before[at] else {
                    Issue.record("Changed at \(x), \(y)")
                    return
                }
            }
        }
    }

    /// A stripe pattern as fine as letters is in the file before, and not after.
    @Test func theFileHasTheBlurToo() throws {
        let context = try context(1000, 800, CGColorSpace.sRGB)
        context.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 1000, height: 800))
        context.setFillColor(red: 0, green: 0, blue: 0, alpha: 1)
        for x in stride(from: 300, to: 700, by: 20) { context.fill(CGRect(x: x, y: 300, width: 10, height: 200)) }
        let image = try #require(context.makeImage())
        func contrast(_ data: Data) throws -> Int {
            let pixels = try read(data)
            let row = (310..<690).map { Int(pixels.bytes[(400 * 1000 + $0) * 4]) }
            return (row.max() ?? 0) - (row.min() ?? 0)
        }
        #expect(try contrast(ReadyPhoto(image, blurs: []).picture) > 200)
        let blur = PhotoBlur(CGRect(x: 0.29, y: 0.36, width: 0.42, height: 0.28))
        #expect(try contrast(ReadyPhoto(image, blurs: [blur]).picture) < 40)
    }

    @Test func aBlurStaysInThePicture() {
        #expect(PhotoBlur(CGRect(x: -0.1, y: 0.9, width: 0.3, height: 0.3)).box.maxY == 1)
        #expect(PhotoBlur(CGRect(x: 2, y: 2, width: 1, height: 1)).box == .zero)
        let blurs = [CGRect(x: 0, y: 0, width: 0.5, height: 0.5), CGRect(x: 0.4, y: 0.4, width: 0.5, height: 0.5)]
            .map { PhotoBlur($0) }
        #expect(PhotoBlur.index(at: CGPoint(x: 0.45, y: 0.45), in: blurs) == 1)
        #expect(PhotoBlur.index(at: CGPoint(x: 0.1, y: 0.1), in: blurs) == 0)
        #expect(PhotoBlur.index(at: CGPoint(x: 0.95, y: 0.1), in: blurs) == nil)
    }

    // MARK: Finding

    @Test func findsADrawnFace() async throws {
        let context = try context(1600, 1200, CGColorSpace.sRGB)
        context.setFillColor(red: 0.45, green: 0.55, blue: 0.5, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 1600, height: 1200))
        DrawnFace.draw(in: context, middle: CGPoint(x: 1100, y: 800), size: 260)
        let image = try #require(context.makeImage())
        let parts = try #require(await VisionFinder().parts(of: image))
        #expect(parts.count == 1 && parts.allSatisfy(\.isFound), "\(parts)")
        // From the hair to the chin, counted from the top.
        let box = try #require(parts.first).box
        #expect(
            box.contains(CGRect(x: 1000 / 1600.0, y: 280 / 1200.0, width: 200 / 1600.0, height: 260 / 1200.0)), "\(box)"
        )
        #expect(box.width < 0.4 && box.height < 0.6)
    }

    @Test func findsNothingInALandscape() async throws {
        #expect(await VisionFinder().parts(of: try plain(1600, 1200)) == [])
    }

    @Test func findsADrawnPlate() async throws {
        let context = try context(1600, 1200, CGColorSpace.sRGB)
        context.setFillColor(red: 0.35, green: 0.36, blue: 0.4, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 1600, height: 1200))
        context.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
        context.fill(CGRect(x: 600, y: 400, width: 400, height: 200))
        let font = CTFontCreateWithName("Helvetica-Bold" as CFString, 80, nil)
        let text = NSAttributedString(
            string: "ABC 1234",
            attributes: [
                .init(kCTFontAttributeName as String): font,
                .init(kCTForegroundColorAttributeName as String): CGColor(red: 0.1, green: 0.15, blue: 0.4, alpha: 1),
            ])
        context.textPosition = CGPoint(x: 620, y: 470)
        CTLineDraw(CTLineCreateWithAttributedString(text), context)
        let image = try #require(context.makeImage())
        let parts = try #require(await VisionFinder().parts(of: image))
        #expect(parts.contains { $0.box.contains(CGPoint(x: 0.5, y: 1 - 500 / 1200.0)) }, "\(parts)")
    }

    /// A sign on the trail has words and numbers too.
    @Test(arguments: [
        ("ABC 1234", VisionFinder.Likeness.plate), ("1ABC23", .plate), ("4LVR-55", .plate), ("HIKE01", .perhaps),
        ("123456", .perhaps), ("Trail 4", .none), ("NORTH", .none), ("2026", .perhaps), ("3.5 mi", .none),
        ("Closed 11/30", .none), ("North Country Trail", .none),
    ])
    func knowsWhatAPlateLooksLike(_ text: String, _ likeness: VisionFinder.Likeness) {
        #expect(VisionFinder.likeness(text) == likeness)
    }
}
