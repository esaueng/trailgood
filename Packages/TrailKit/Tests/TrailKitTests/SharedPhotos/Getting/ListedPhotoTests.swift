import CryptoKit
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers

@testable import TrailKit

/// A picture drawn here, so that no test needs a photo that somebody has taken.
func drawnPicture(_ shade: Double = 0.5, width: Int = 64, height: Int = 48, as type: UTType = .jpeg) throws -> Data {
    let context = try #require(
        CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
    context.setFillColor(red: shade, green: 0.6, blue: 1 - shade, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    let data = NSMutableData()
    let target = try #require(
        CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil))
    CGImageDestinationAddImage(target, try #require(context.makeImage()), nil)
    #expect(CGImageDestinationFinalize(target))
    return data as Data
}

/// An entry of the list as the service writes it.
func photoEntry(
    _ id: String, _ trail: String = "bell-trail", at place: [Double] = [45.01, -83.5], month: String = "2026-12",
    of picture: Data = Data([1]), width: Int = 64, height: Int = 48
) -> [String: any Sendable] {
    [
        "id": id, "trail": trail, "at": place, "month": month, "sha256": SHA256.hash(data: picture).hex,
        "bytes": picture.count, "width": width, "height": height,
    ]
}

func photoList(_ entries: [[String: any Sendable]], number: Int? = 1) throws -> Data {
    var list: [String: any Sendable] = ["format": 1, "mark": "m", "photos": entries]
    list["number"] = number
    return try JSONSerialization.data(withJSONObject: list)
}

func photoID(_ number: Int) -> String { String(format: "%032x", number) }

struct ListedPhotoTests {
    private let now = try! Date("2027-01-01T12:00:00Z", strategy: .iso8601)

    @Test func readsTheExampleOfTheContract() throws {
        let hash = String(repeating: "0a", count: 32)
        let text = """
            {"format":1,"mark":"5d0c","number":1798765432100,"later":[],"photos":[
            {"id":"\(photoID(7))","trail":"aspen-trail","at":[44.7601,-85.7402],"month":"2026-12","sha256":"\(hash)",\
            "bytes":171234,"width":1280,"height":960,"later":1}]}
            """
        let photo = try #require(try PhotoList.read(Data(text.utf8), at: now).first)
        #expect(photo.id == photoID(7) && photo.trail == "aspen-trail" && photo.bytes == 171234)
        #expect(photo.place == Coordinate(latitude: 44.7601, longitude: -85.7402))
        #expect(photo.month.year == 2026 && photo.month.month == 12 && photo.width == 1280 && photo.height == 960)
    }

    /// One odd entry doesn't take the others with it.
    @Test(arguments: [
        ("id", "../../../mine.json" as any Sendable), ("id", String(repeating: "A", count: 32)), ("id", "abc"),
        ("id", 5), ("trail", ""), ("trail", "Aspen Trail"), ("trail", "../x"),
        ("trail", String(repeating: "a", count: 101)), ("at", [45.0]), ("at", [45.0, -83.5, 1]), ("at", [-83.5, 45.0]),
        ("at", [41.0, -83.5]), ("at", "here"), ("month", "2014-12"), ("month", "2026-13"), ("month", "2026-00"),
        ("month", "2026-1"), ("month", "+026-12"), ("month", "2026-12-24"), ("month", "2027-02"), ("month", 202612),
        ("sha256", "00"), ("sha256", String(repeating: "g", count: 64)), ("bytes", 0), ("bytes", -1),
        ("bytes", 1_000_001), ("bytes", 1.5), ("width", 0), ("width", 1601), ("height", 0), ("height", 100_000),
        ("height", NSNull()),
    ])
    func leavesOutWhatIsOdd(field: String, value: any Sendable) throws {
        var odd = photoEntry(photoID(1))
        odd[field] = value
        let list = try photoList([photoEntry(photoID(2)), odd, photoEntry(photoID(3))])
        #expect(try PhotoList.read(list, at: now).map(\.id) == [photoID(2), photoID(3)])
    }

    @Test func leavesOutWhatIsMissingOrThereTwice() throws {
        for field in photoEntry(photoID(1)).keys {
            var odd = photoEntry(photoID(1))
            odd[field] = nil
            #expect(try PhotoList.read(photoList([odd]), at: now).isEmpty)
        }
        let twice = [photoEntry(photoID(1)), photoEntry(photoID(1), "other-trail")]
        #expect(try PhotoList.read(photoList(twice), at: now).map(\.trail) == ["bell-trail"])
    }

    /// At noon in London on the last day of the year it is next year on some islands.
    @Test func takesTheMonthThatItIsAnywhere() throws {
        let list = try photoList([photoEntry(photoID(1), month: "2027-01")])
        #expect(try PhotoList.read(list, at: now.addingTimeInterval(-86_400)).count == 1)
        #expect(try PhotoList.read(list, at: now.addingTimeInterval(-2 * 86_400)).isEmpty)
    }

    @Test func refusesWhatIsNoList() throws {
        for text in ["", "[]", "{}", #"{"format":2,"photos":[]}"#, #"{"format":1,"photos":{}}"#] {
            #expect(throws: (any Error).self) { try PhotoList.read(Data(text.utf8)) }
        }
        #expect(throws: CocoaError.self) { try PhotoList.read(Data(repeating: 32, count: PhotoList.largest + 1)) }
    }

    /// The longest one that the service may give, of which no more is looked at.
    @Test func readsTheLongestList() throws {
        let list = try photoList((0..<PhotoList.most + 5).map { photoEntry(photoID($0)) })
        #expect(list.count < PhotoList.largest)
        let clock = ContinuousClock()
        let start = clock.now
        #expect(try PhotoList.read(list, at: now).count == PhotoList.most)
        print("50,000 photos, \(list.count / 1_000_000) MB, read in \(start.duration(to: clock.now))")
    }

    @Test func onlyItsOwnPictureIsGood() throws {
        let picture = try drawnPicture()
        func photo(of data: Data, width: Int = 64, height: Int = 48) throws -> ListedPhoto {
            try #require(
                try PhotoList.read(
                    photoList([photoEntry(photoID(1), of: data, width: width, height: height)]), at: now
                ).first)
        }
        #expect(try photo(of: picture).isPicture(picture))
        #expect(try !photo(of: picture).isPicture(drawnPicture(0.2)))
        #expect(try !photo(of: picture).isPicture(picture + [0]))
        // Larger than the list says, turned, another kind of picture, and none at all.
        #expect(try !photo(of: picture, width: 63).isPicture(picture))
        #expect(try !photo(of: picture, width: 48, height: 64).isPicture(picture))
        let png = try drawnPicture(as: .png)
        #expect(try !photo(of: png).isPicture(png))
        let text = Data("No picture".utf8)
        #expect(try !photo(of: text).isPicture(text))
    }
}
