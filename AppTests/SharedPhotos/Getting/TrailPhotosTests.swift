import CryptoKit
import Foundation
import Synchronization
import Testing
import UIKit

@testable import TrailKit

/// When the app asks for photos of other hikers, and what it says about them. What is asked for and what comes back is tested in TrailKit.
@MainActor
struct TrailPhotosTests {
    private final class Box: PhotoListBox {
        let asked = Mutex<[String]>([])
        let problem = Mutex<RouteBoxProblem?>(nil)
        let given = Mutex(Data())
        let pictures = Mutex<[String: Data]>([:])

        private func ask(_ what: String) throws(RouteBoxProblem) {
            asked.withLock { $0.append(what) }
            if let problem = problem.withLock({ $0 }) { throw problem }
        }
        func list() async throws(RouteBoxProblem) -> Data {
            try ask("list")
            return given.withLock { $0 }
        }
        func picture(of photo: ListedPhoto) async throws(RouteBoxProblem) -> Data {
            try ask("picture")
            guard let data = pictures.withLock({ $0[photo.id] }) else { throw .refused }
            return data
        }
        func report(_ id: ListedPhoto.ID, for reason: String) async throws(RouteBoxProblem) {
            try ask("report \(reason)")
        }
    }

    private let box = Box()
    private let photos: TrailPhotos
    private let shelf: PhotoShelf
    private var asked: [String] { box.asked.withLock { $0 } }
    private var moment = TrailPhotos.Moment(
        areWanted: true, regions: ["north"], edition: 1, connection: .wifi, isOnAHike: false)
    private let ids = (1...3).map { String(format: "%032x", $0) }

    init() throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        shelf = PhotoShelf(folder: folder)
        photos = TrailPhotos(.init(shelf: shelf, box: box), pause: .milliseconds(100))
        let trails = ["bell-trail", "bell-trail", "far-trail"]
        let entries = zip(ids, trails).map { id, trail in
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            let data = UIGraphicsImageRenderer(size: CGSize(width: 40, height: 30), format: format)
                .jpegData(withCompressionQuality: 0.8) { context in
                    UIColor.systemTeal.setFill()
                    context.fill(CGRect(x: 0, y: 0, width: 40, height: 30))
                }
            box.pictures.withLock { $0[id] = data }
            return [
                "id": id, "trail": trail, "at": [45.0, -84.0], "month": "2026-12", "bytes": data.count,
                "sha256": SHA256.hash(data: data).hex, "width": 40, "height": 30,
            ] as [String: Any]
        }
        let list = try JSONSerialization.data(withJSONObject: ["format": 1, "number": 1, "photos": entries])
        box.given.withLock { $0 = list }
        photos.isInFront = true
    }

    private func take(_ moment: TrailPhotos.Moment) { photos.take(moment) { $0 == "far-trail" ? "south" : "north" } }

    private func until(_ isTrue: () -> Bool) async throws {
        for _ in 0..<500 where !isTrue() { try await Task.sleep(for: .milliseconds(10)) }
        #expect(isTrue())
    }

    /// Merging all of this may change nothing for anybody.
    @Test func switchedOffItDoesNothing() async throws {
        #expect(!HikerPhotos.isLive)
        #expect(!TrailPhotos().isOffered)
        let off = TrailPhotos(nil)
        off.isInFront = true
        off.take(moment) { _ in "north" }
        off.cameToFront()
        try off.hide(ids[0])
        try off.report(ids[0], for: .person)
        try await Task.sleep(for: .milliseconds(200))
        #expect(!off.isOffered && off.photos.isEmpty && off.bytes == 0 && asked.isEmpty)
    }

    @Test func getsThoseOfTheRegionsThatAreHere() async throws {
        take(moment)
        try await until { photos.photos["bell-trail"]?.count == 2 }
        #expect(photos.photos["far-trail"] == nil && photos.bytes > 0)
        #expect(asked == ["list", "picture", "picture"])
        // The map of the other region comes, and goes.
        var both = moment
        both.regions.insert("south")
        take(both)
        try await until { photos.photos["far-trail"]?.count == 1 }
        take(moment)
        try await until { photos.photos["far-trail"] == nil }
        #expect(asked.count == 4)
    }

    /// Before the maps are read there seem to be none, and everything would be deleted.
    @Test func waitsUntilItKnowsWhatIsHere() async throws {
        photos.cameToFront()
        try await Task.sleep(for: .milliseconds(200))
        #expect(asked.isEmpty)
    }

    @Test func asksForNothingDuringAHikeOrInTheBackground() async throws {
        var hiking = moment
        hiking.isOnAHike = true
        take(hiking)
        photos.cameToFront()
        try await Task.sleep(for: .milliseconds(200))
        #expect(asked.isEmpty)
        photos.isInFront = false
        take(moment)
        try await Task.sleep(for: .milliseconds(200))
        #expect(asked.isEmpty)
        photos.isInFront = true
        photos.cameToFront()
        try await until { photos.photos["bell-trail"]?.count == 2 }
    }

    @Test func picturesWaitForWiFi() async throws {
        var cellular = moment
        cellular.connection = .cellular
        take(cellular)
        try await until { asked == ["list"] }
        try await Task.sleep(for: .milliseconds(200))
        #expect(asked == ["list"] && photos.photos.isEmpty)
        take(moment)
        try await until { photos.photos["bell-trail"]?.count == 2 }
    }

    @Test func turnedOffAllAreGone() async throws {
        take(moment)
        try await until { photos.photos["bell-trail"]?.count == 2 }
        var off = moment
        (off.areWanted, off.connection) = (false, .none)
        take(off)
        try await until { photos.photos.isEmpty && photos.bytes == 0 }
        #expect(shelf.bytes() == 0)
    }

    /// It is gone at once, and the report leaves when it can, also when iOS says all along that there is a connection.
    @Test func aReportTriesAgain() async throws {
        take(moment)
        try await until { photos.photos["bell-trail"]?.count == 2 }
        box.problem.withLock { $0 = .noConnection }
        try photos.report(ids[0], for: .person)
        #expect(photos.photos["bell-trail"]?.map(\.id) == [ids[1]])
        try await until { asked.count { $0 == "report person" } >= 2 }
        box.problem.withLock { $0 = nil }
        try await until { (try? shelf.reports.isEmpty) == true }
        try photos.hide(ids[1])
        #expect(photos.photos["bell-trail"]?.isEmpty == true)
        photos.cameToFront()
        try await Task.sleep(for: .milliseconds(200))
        #expect(photos.photos["bell-trail"]?.isEmpty ?? true)
        #expect(asked.allSatisfy { !$0.contains("hide") })
    }

    // MARK: Words

    /// The service knows these, and no others.
    @Test func theReasonsAreThoseOfTheContract() {
        #expect(
            Set(PhotoReport.allCases.map(\.rawValue)) == [
                "intimate", "child", "person", "private", "violence", "hate", "place", "copyright", "other",
            ])
        #expect(Set(PhotoReport.allCases.map(\.words)).count == 9)
    }

    @Test func saysWhatItIsAndFromWhen() async throws {
        take(moment)
        try await until { photos.photos["bell-trail"]?.count == 2 }
        let photo = try #require(photos.photos["bell-trail"]?.first)
        #expect(TrailPhotoWords.month(photo.month) == "December 2026")
        #expect(TrailPhotoWords.month(photo.month, isShort: true) == "Dec 2026")
        let far = PlacedPhoto(photo: photo, fromStart: 1931)
        #expect(
            TrailPhotoWords.spoken(far, on: "Bell Trail")
                == "Photo from a hiker, on Bell Trail, \(Units.spoken("\(Units.short(1931)) from the start")), December 2026"
        )
        let unknown = PlacedPhoto(photo: photo, fromStart: nil)
        #expect(
            TrailPhotoWords.spoken(unknown, on: "Bell Trail") == "Photo from a hiker, on Bell Trail, December 2026")
        #expect(TrailPhotoWords.place(PlacedPhoto(photo: photo, fromStart: 10)) == "At the start")
        #expect(TrailPhotoWords.onMap(0) == "" && TrailPhotoWords.onMap(1) == ", with 1 photo from hikers")
    }
}
