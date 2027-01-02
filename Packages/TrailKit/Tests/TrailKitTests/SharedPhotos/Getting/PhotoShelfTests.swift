import Foundation
import Testing

@testable import TrailKit

struct PhotoShelfTests {
    private let folder: URL
    private let shelf: PhotoShelf
    private let now = Date.now
    /// "north-…" is in the region north, and so on. Of "no-…" nobody knows anything.
    private let region: @Sendable (Hike.ID) -> Region.ID? = {
        $0.hasPrefix("no-") ? nil : $0.split(separator: "-").first.map(String.init)
    }

    init() throws {
        folder = try temporaryFolder().appending(path: "Photos", directoryHint: .isDirectory)
        shelf = PhotoShelf(folder: folder, most: 3)
    }

    private func wanted(_ regions: Set<String>) throws -> [String] {
        try shelf.wanted(in: regions, region: region).map(\.id)
    }

    @Test func wantsTheNewestOfEachRegionInTheOrderOfTheList() throws {
        #expect(try wanted(["north"]).isEmpty)
        let trails = [
            "north-a", "south-a", "north-b", "no-trail", "north-a", "west-a", "north-c", "south-b",
        ]
        try shelf.take(photoList(trails.enumerated().map { photoEntry(photoID($0), $1) }))
        #expect(try wanted(["north"]) == [0, 2, 4].map(photoID))
        #expect(try wanted(["north", "south"]) == [0, 1, 2, 4, 7].map(photoID))
        #expect(try wanted([]).isEmpty && wanted(["east"]).isEmpty)
        // Nothing is fetched in the place of a hidden one: that would tell that something was hidden.
        try shelf.hide(photoID(2))
        #expect(try wanted(["north"]) == [0, 4].map(photoID))
    }

    @Test func anOlderListChangesNothing() throws {
        func number(_ days: Double) -> Int { Int((now.timeIntervalSince1970 + days * 86_400) * 1000) }
        func take(_ id: Int, _ number: Int?) throws {
            try shelf.take(photoList([photoEntry(photoID(id), "north-a")], number: number))
        }
        try take(1, number(-1))
        try take(2, number(-2))
        try take(3, nil)
        #expect(try wanted(["north"]) == [photoID(1)])
        try take(4, number(-1))
        #expect(try wanted(["north"]) == [photoID(4)])
        // One from the future doesn't keep the others out.
        try take(5, number(2))
        try take(6, number(0))
        #expect(try wanted(["north"]) == [photoID(6)])
        #expect(throws: (any Error).self) { try shelf.take(Data("no list".utf8)) }
        #expect(try wanted(["north"]) == [photoID(6)])
    }

    @Test func aDayLaterItIsOld() throws {
        #expect(shelf.isOld())
        try shelf.take(photoList([]))
        #expect(!shelf.isOld() && !shelf.isOld(at: now.addingTimeInterval(80_000)))
        #expect(shelf.isOld(at: now.addingTimeInterval(86_500)) && shelf.isOld(at: now.addingTimeInterval(-3600)))
    }

    /// Puts this many on the trail north-a.
    private func fill(_ count: Int) throws -> [ListedPhoto] {
        let pictures = try (0..<count).map { try drawnPicture(Double($0) / 10) }
        try shelf.take(photoList(pictures.enumerated().map { photoEntry(photoID($0), "north-a", of: $1) }))
        let photos = try shelf.wanted(in: ["north"], region: region)
        for photo in photos { try shelf.put(pictures[Int(photo.id, radix: 16)!], as: photo) }
        return photos
    }

    @Test func keepsPicturesOutOfBackupsAndCountsThem() throws {
        let photos = try fill(3)
        #expect(shelf.here(photos) == photos)
        #expect(shelf.bytes() > photos.reduce(0) { $0 + $1.bytes })
        let values = try folder.resourceValues(forKeys: [.isExcludedFromBackupKey])
        #expect(values.isExcludedFromBackup == true)
        #expect(throws: CocoaError.self) { try shelf.put(Data([1]), as: photos[0]) }
        shelf.keep(only: [photos[1]])
        #expect(shelf.here(photos) == [photos[1]])
        #expect(!FileManager.default.fileExists(atPath: shelf.file(of: photos[0]).path))
    }

    @Test func aHiddenOneIsGoneForGood() throws {
        let photos = try fill(3)
        try shelf.hide(photos[0].id)
        try shelf.report(photos[1].id, for: "person")
        try shelf.report(photos[1].id, for: "person")
        #expect(shelf.here(photos) == [photos[2]])
        #expect(try shelf.reports == [.init(id: photos[1].id, reason: "person")])
        // It was on its way.
        try shelf.put(drawnPicture(0), as: photos[0])
        #expect(shelf.here(photos) == [photos[2]])
        // Also after the hiker has turned them off and on, and with the list of another day.
        shelf.empty()
        #expect(shelf.bytes() == 0 && shelf.isOld())
        #expect(try fill(3) == [photos[2]])
        #expect(try shelf.reports.count == 1)
        try shelf.hasLeft(shelf.reports[0])
        #expect(try shelf.reports.isEmpty && shelf.isHidden(photos[1].id))
    }

    /// The same ID with another picture is another picture.
    @Test func aPictureThatHasChangedIsNotUsed() throws {
        let old = try fill(1)[0]
        try shelf.take(photoList([photoEntry(old.id, "north-a", of: drawnPicture(0.9))]))
        let new = try shelf.wanted(in: ["north"], region: region)
        #expect(new.map(\.id) == [old.id] && shelf.here(new).isEmpty)
        shelf.keep(only: new)
        #expect(shelf.bytes() < old.bytes + 1000 && shelf.here([old]).isEmpty)
    }

    /// Nobody may see again what they have hidden.
    @Test func showsNothingWhenItCannotKnowWhatIsHidden() throws {
        _ = try fill(2)
        try FileManager.default.createDirectory(
            at: folder.appending(path: "mine.json"), withIntermediateDirectories: true)
        #expect(throws: (any Error).self) { try shelf.wanted(in: ["north"], region: region) }
        #expect(throws: (any Error).self) { try shelf.hide(photoID(1)) }
    }
}
