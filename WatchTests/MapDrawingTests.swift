import CoreGraphics
import Foundation
import Testing
import TrailKit

@testable import TrailGoodWatch

struct MapDrawingTests {
    static let size = CGSize(width: 208, height: 248)
    static let falls = WorldPoint(Coordinate(latitude: 46.57, longitude: -85.06))
    /// A few squares of the real maps, from the tests of TrailKit. (c) OpenStreetMap contributors.
    static let file = URL(filePath: #filePath).deletingLastPathComponent()
        .appending(path: "../Packages/TrailKit/Tests/TrailKitTests/Map/Fixtures/around.pmtiles").standardized

    // MARK: Where things are

    @Test func aPlaceOnTheScreenStaysWhileTheMapComesCloser() {
        let camera = MapCamera(middle: Self.falls, zoom: 11.3)
        let finger = CGPoint(x: 30, y: 200)
        let place = camera.place(at: finger, in: Self.size)
        for zoom in [6.0, 11.4, 17] {
            let point = camera.zoomed(to: zoom, around: finger, in: Self.size).point(place, in: Self.size)
            #expect(hypot(point.x - finger.x, point.y - finger.y) < 0.001)
        }
        #expect(camera.point(Self.falls, in: Self.size) == CGPoint(x: 104, y: 124))
    }

    @Test func itGoesFromAllOfMichiganToHalfAMetre() {
        for size in [CGSize(width: 162, height: 197), Self.size] {
            let state = MapCamera.wholeState(size)
            for place in [MapCamera.state.least, MapCamera.state.most] {
                let point = state.point(place, in: size)
                #expect(CGRect(origin: .zero, size: size).insetBy(dx: -0.01, dy: -0.01).contains(point))
            }
            #expect(MapCamera(middle: Self.falls, zoom: 1).limited(size).zoom == state.zoom)
            let close = MapCamera(middle: Self.falls, zoom: 30).limited(size)
            #expect((0.45...0.55).contains(close.metres))
        }
        let far = MapCamera(middle: WorldPoint(x: 0.9, y: .infinity), zoom: 9).limited(Self.size)
        let corner = far.point(MapCamera.state.most, in: Self.size)
        #expect(hypot(corner.x - Self.size.width, corner.y - Self.size.height) < 0.01)
        #expect(abs(MapCamera.zoom(metres: 0.5, at: Self.falls) - 17.75) < 0.1)
    }

    /// Side by side without a gap and without lying over each other, at every zoom.
    @Test(arguments: [5.0, 9.125, 13.5, 14.375, 17.75]) func picturesCoverTheScreen(zoom: Double) {
        let camera = MapCamera(middle: Self.falls, zoom: zoom).onPixels(2)
        let ids = MapPictureID.covering(camera, step: MapPictureID.step(zoom), size: Self.size)
        #expect((1...9).contains(ids.count))
        let frames = ids.map { $0.pixels(2) }
        let world = camera.world * 2
        let screen = CGRect(
            x: (camera.middle.x * world).rounded() - 208, y: (camera.middle.y * world).rounded() - 248, width: 416,
            height: 496)
        #expect(frames.reduce(CGRect.null) { $0.union($1) }.contains(screen))
        #expect(frames.allSatisfy { $0.integral == $0 && $0.width > 300 && $0.width < 730 })
        for (index, one) in frames.enumerated() {
            for other in frames[(index + 1)...] { #expect(one.intersection(other).isEmpty) }
        }
        let area = frames.reduce(0) { $0 + $1.width * $1.height }
        let whole = frames.reduce(CGRect.null) { $0.union($1) }
        #expect(area == whole.width * whole.height)
        // The one in the middle comes first.
        #expect(frames[0].insetBy(dx: -1, dy: -1).contains(CGPoint(x: screen.midX, y: screen.midY)))
    }

    // MARK: Pictures

    private func pixels(_ image: CGImage) -> [UInt32] {
        var pixels = [UInt32](repeating: 0, count: image.width * image.height)
        pixels.withUnsafeMutableBytes { bytes in
            let context = CGContext(
                data: bytes.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8,
                bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
            context?.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        return pixels
    }

    /// What goes over the edge of a picture goes on in the next one: a row of pixels looks like the one beside it.
    @Test func noPictureEndsAtItsEdge() throws {
        let files = MapFiles([Self.file])
        let square = MapTileID(zoom: 14, at: Self.falls)
        // Both are in the same square of the file.
        let left = try #require(MapTileID(zoom: 14, x: square.x & ~1, y: square.y))
        let right = try #require(MapTileID(zoom: 14, x: left.x + 1, y: square.y))
        let pictures = try [left, right].map { square -> (CGImage, [UInt32]) in
            let id = MapPictureID(step: MapPictureID.step(14), square: square)
            let image = try #require(
                MapPainter().picture(id, ground: files.tile(for: square.parent(at: 13)), trails: []))
            return (image, pixels(image))
        }
        let (width, height) = (pictures[0].0.width, pictures[0].0.height)
        #expect(height == pictures[1].0.height)
        #expect(Set(pictures[0].1).count > 20)
        func column(_ picture: Int, _ x: Int) -> [UInt32] {
            (0..<height).map { pictures[picture].1[$0 * pictures[picture].0.width + x] }
        }
        func difference(_ a: [UInt32], _ b: [UInt32]) -> Int { zip(a, b).count { $0 != $1 } }
        let across = difference(column(0, width - 1), column(1, 0))
        let inside = difference(column(0, width - 3), column(0, width - 2))
        #expect(across <= inside + height / 12, "\(across) and \(inside) of \(height)")
    }

    @Test func withoutAFileThereIsPlainLand() throws {
        let square = MapTileID(zoom: 9, at: Self.falls)
        let id = MapPictureID(step: MapPictureID.step(9), square: square)
        let image = try #require(MapPainter().picture(id, ground: nil, trails: [MapTrails()]))
        #expect(Set(pixels(image)).count == 1)
    }

    /// What is closed, or could be, never looks like a trail with no closure listed.
    @Test func everyTrailLooksLikeWhatIsKnownOfIt() {
        let looks = MapTrails.Look.allCases.map { MapLine.style(of: $0) }
        #expect(looks.allSatisfy { !$0.isEmpty })
        func isRed(_ look: MapTrails.Look) -> Bool { MapLine.style(of: look).contains { $0.color == .stop } }
        #expect(isRed(.closed) && isRed(.somewhereClosed))
        #expect(!isRed(.noneListed) && !isRed(.mayBePrivate))
        #expect(MapLine.style(of: .mayBePrivate).allSatisfy { $0.dots != nil })
    }

    // MARK: Names

    private func wish(_ text: String, order: Double, at point: CGPoint, in camera: MapCamera) -> MapNameWish {
        MapNameWish(
            text: text, style: .init(size: 13, color: MapNameWish.ink), order: order,
            place: camera.place(at: point, in: Self.size))
    }

    @Test func noNameLiesOverAnother() throws {
        let camera = MapCamera(middle: Self.falls, zoom: 12)
        let letters = MapLetters()
        let wishes = (0..<200).map { number in
            wish(
                ["Paradise", "Whitefish Point", "Eckerman", "Hulbert Lake", "Emerson \(number)"][number % 5],
                order: Double(number % 17), at: CGPoint(x: number * 37 % 208, y: number * 59 % 248), in: camera)
        }
        let taken = [CGRect(x: 0, y: 200, width: 90, height: 48), CGRect(x: 150, y: 0, width: 58, height: 40)]
        let names = MapNameLayout.names(
            wishes, in: camera, Self.size, clear: taken, shown: [], picture: letters.picture)
        #expect(names.count > 5)
        #expect(Set(names.map(\.id)).count == names.count)
        let frames = names.map { $0.frame(in: camera, Self.size) }
        for (index, frame) in frames.enumerated() {
            #expect(CGRect(origin: .zero, size: Self.size).contains(frame))
            #expect(!taken.contains { $0.intersects(frame) })
            #expect(!frames[(index + 1)...].contains { $0.intersects(frame) })
        }
    }

    /// So close to the edge that its name would stick out. Of all Michigan that is where Detroit is.
    @Test func aTownAtTheEdgeHasItsName() throws {
        let camera = MapCamera(middle: Self.falls, zoom: 9)
        for x in [6.0, 200] {
            let place = camera.place(at: CGPoint(x: x, y: 100), in: Self.size)
            let town = try #require(MapNameWish(.city, "Grand Rapids", rank: 11, at: place, zoom: 9))
            let names = MapNameLayout.names(
                [town], in: camera, Self.size, clear: [], shown: [], picture: MapLetters().picture)
            let frame = try #require(names.first).frame(in: camera, Self.size)
            #expect(frame.minX >= 0 && frame.maxX <= Self.size.width && frame.minX <= x && frame.maxX >= x)
        }
    }

    /// While the map moves a little the same names stay, even when another one would come first.
    @Test func aNameThatIsThereStays() {
        let camera = MapCamera(middle: Self.falls, zoom: 12)
        let wishes = [
            wish("First", order: 10, at: CGPoint(x: 100, y: 100), in: camera),
            wish("Second", order: 14, at: CGPoint(x: 104, y: 103), in: camera),
        ]
        func names(_ shown: Set<String>) -> [String] {
            MapNameLayout.names(
                wishes, in: camera, Self.size, clear: [], shown: shown, picture: MapLetters().picture
            ).map(\.id)
        }
        #expect(names([]) == ["First||1"])
        #expect(names(["Second|"]) == ["Second||1"])
    }

    @Test func roadsHaveTheirNumberOnASign() {
        for (name, number) in [
            ("I 75", "I 75"), ("M 72;US 23", "M 72"), ("US 131 Business", ""),
            ("M-119", "M-119"), ("F-32", "F-32"), ("Main Street", ""), ("H 58", "H 58"), ("", ""), (";", ""),
        ] {
            #expect(MapNameWish.roadNumber(name) ?? "" == number)
        }
    }

    @Test func longNamesTakeTwoRows() {
        #expect(MapLetters.rows("Paradise") == ["Paradise"])
        #expect(MapLetters.rows("Sault Sainte Marie") == ["Sault", "Sainte Marie"])
        #expect(MapLetters.rows("Hartwick Pines State Park") == ["Hartwick Pines", "State Park"])
        #expect(MapLetters.rows("Kitch-iti-kipi-Springs") == ["Kitch-iti-kipi-Springs"])
    }

    @Test func theLetteringIsInOurOwnType() throws {
        let camera = MapCamera(middle: Self.falls, zoom: 12)
        let (image, size) = try #require(MapLetters().picture(wish("Paradise", order: 1, at: .zero, in: camera)))
        #expect((50...75).contains(size.width) && (14...22).contains(size.height))
        #expect(image.width == Int(size.width * 2))
        var noted = wish("Paradise", order: 1, at: .zero, in: camera)
        noted.note = "Partly closed"
        let withNote = try #require(MapLetters().picture(noted))
        #expect(withNote.size.height > size.height + 8)
    }

    @Test func milwaukeeIsNotInMichigan() {
        func isIn(_ latitude: Double, _ longitude: Double) -> Bool {
            MapCamera.isInState(WorldPoint(Coordinate(latitude: latitude, longitude: longitude)))
        }
        let ours = [
            (42.33, -83.05), (42.96, -85.67), (46.54, -87.4), (46.45, -90.17), (47.47, -87.89), (45.11, -87.61),
            (46.49, -84.35), (41.92, -83.4), (42.11, -86.45), (48.0, -88.9),
        ]
        #expect(ours.allSatisfy { isIn($0.0, $0.1) })
        let others = [
            (43.04, -87.91), (44.51, -88.02), (44.26, -88.4), (41.65, -83.54), (41.68, -86.25), (41.88, -87.63),
        ]
        #expect(others.allSatisfy { !isIn($0.0, $0.1) })
    }
}
