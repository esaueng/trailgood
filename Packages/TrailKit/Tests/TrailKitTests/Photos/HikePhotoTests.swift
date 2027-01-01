import Foundation
import Synchronization
import Testing
import WaterKit

@testable import TrailKit

extension HikeStore {
    /// On the recording that there is.
    func add(_ photo: HikePhoto, picture: Data, to hike: HikeRecording.ID) throws -> AddedPhoto {
        guard let recording = saved(hike) else { return .hikeIsGone }
        return try add(photo, picture: picture, to: hike, on: version(of: recording))
    }
}

/// The files of the photos of a hike.
struct HikePhotoTests {
    private var store: HikeStore
    private let hike: HikeRecording
    private var folder: URL { store.folder(of: hike).appending(path: "Photos") }

    init() throws {
        store = HikeStore(root: try temporaryFolder())
        hike = try Self.save(in: store)
    }

    private static func save(in store: HikeStore) throws -> HikeRecording {
        var hike = HikeRecording(hike: testHike(), startedAt: 1000)
        hike.end(.init(at: 2000, distance: 1000))
        try store.save(hike)
        return hike
    }

    private func photo(_ along: Double? = nil, takenAt: Double? = nil, addedAt: Double = 0) -> HikePhoto {
        HikePhoto(
            takenAt: takenAt, spot: along.map { PhotoSpot(place: at($0, 0), along: $0) }, addedAt: addedAt)
    }

    private func files(_ folder: URL) -> [String] {
        (FileManager.default.enumerator(atPath: folder.path)?.allObjects as? [String] ?? []).sorted()
    }

    @Test func areThereInTheOrderOfTheWalk() throws {
        #expect(store.photos(of: hike.id).isEmpty && store.allPhotos() == (0, 0))
        let order = [
            photo(100), photo(700, takenAt: 5), photo(700, takenAt: 9), photo(takenAt: 3), photo(addedAt: 1),
            photo(addedAt: 2),
        ]
        for (index, photo) in order.enumerated().reversed() {
            #expect(try store.add(photo, picture: Data("\(index)".utf8), to: hike.id) == .added(photo))
        }
        #expect(store.photos(of: hike.id) == order)
        #expect(try Data(contentsOf: store.picture(of: order[2].id, in: hike.id)) == Data("2".utf8))
        let all = store.allPhotos()
        #expect(all.count == 6 && all.bytes > 6)
        // The hike itself is as it was.
        #expect(store.all() == [hike])
    }

    @Test func theSamePictureIsThereOnce() throws {
        _ = try store.add(photo(1), picture: Data("a".utf8), to: hike.id)
        #expect(try store.add(photo(2), picture: Data("a".utf8), to: hike.id) == .wasThere)
        #expect(store.photos(of: hike.id).count == 1)
    }

    @Test func oneThatIsRemovedLeavesNoFiles() throws {
        let (one, other) = (photo(1), photo(2))
        _ = try store.add(one, picture: Data("a".utf8), to: hike.id)
        _ = try store.add(other, picture: Data("b".utf8), to: hike.id)
        try store.remove(one.id, of: hike.id)
        #expect(store.photos(of: hike.id) == [other])
        #expect(files(folder) == [other.id.uuidString] + ["about.json", "photo.jpg"].map { "\(other.id)/\($0)" })
    }

    @Test func goWithTheHike() throws {
        let second = try Self.save(in: store)
        for id in [hike.id, second.id] { _ = try store.add(photo(1), picture: Data("a".utf8), to: id) }
        try store.delete(hike)
        #expect(!FileManager.default.fileExists(atPath: store.folder(of: hike).path))
        #expect(store.photos(of: second.id).count == 1)
        #expect(store.deleteAll().gone == [second.id])
        #expect(!files(store.root).contains { $0.contains("photo") })
        // One that was still on its way doesn't bring the hike back.
        #expect(try store.add(photo(1), picture: Data("a".utf8), to: hike.id) == .hikeIsGone)
        #expect(!FileManager.default.fileExists(atPath: store.folder(of: hike).path))
    }

    /// What an app before this one wrote, without what was added since.
    @Test func oneWithoutANewerFieldIsStillThere() throws {
        let one = photo(100, takenAt: 5)
        _ = try store.add(one, picture: Data("a".utf8), to: hike.id)
        let file = folder.appending(path: "\(one.id)/about.json")
        var about = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        var spot = try #require(about["spot"] as? [String: Any])
        #expect(spot.removeValue(forKey: "isByTime") != nil)
        about["spot"] = spot
        try JSONSerialization.data(withJSONObject: about).write(to: file)
        #expect(store.photos(of: hike.id) == [one])
    }

    /// Nobody can see it or remove it by itself.
    @Test(arguments: [false, true]) func oneThatCannotBeReadGoesWithTheHike(all: Bool) throws {
        let one = photo(100)
        _ = try store.add(one, picture: Data("a".utf8), to: hike.id)
        try Data("{".utf8).write(to: folder.appending(path: "\(one.id)/about.json"))
        #expect(store.photos(of: hike.id).isEmpty && store.allPhotos().count == 1)
        if all { #expect(store.deleteAll() == ([hike.id], [])) } else { try store.delete(hike) }
        #expect(!files(store.root).contains { $0.contains(one.id.uuidString) || $0.contains("photo") })
    }

    /// The app can be closed before any change of the disk. Then a photo is there whole, or not at all.
    @Test func cutOffAnywhereNothingIsHalfThere() throws {
        struct Stop: Error {}
        let whole = photo(1)
        for last in 0..<40 {
            var cut = HikeStore(root: try temporaryFolder())
            let hike = try Self.save(in: cut)
            let done = Mutex(0)
            let isOff = Mutex(false)
            cut.disk.willChange = {
                // Not even what tidies up runs any more then.
                if isOff.withLock({ $0 }) { throw Stop() }
                if done.withLock({
                    $0 += 1; return $0 > last
                }) {
                    isOff.withLock { $0 = true }
                    throw Stop()
                }
            }
            let isAdded = (try? cut.add(whole, picture: Data("a".utf8), to: hike.id)) != nil
            let next = HikeStore(root: cut.root)
            #expect(next.photos(of: hike.id) == (isAdded ? [whole] : []))
            next.tidyPhotos()
            let left = files(next.folder(of: hike).appending(path: "Photos"))
            #expect(left.count == (isAdded ? 3 : 0), "\(left)")
            #expect(next.all() == [hike])
            if isAdded {
                #expect(last > 3)
                return
            }
        }
        Issue.record("It was never added")
    }

    @Test func aFullDiskLeavesNothingHalfThere() throws {
        var full = store
        let first = photo(1)
        _ = try store.add(first, picture: Data("a".utf8), to: hike.id)
        full.disk.willWrite = { throw POSIXError(.ENOSPC) }
        do {
            _ = try full.add(photo(2), picture: Data("b".utf8), to: hike.id)
            Issue.record("There was no room")
        } catch {
            #expect(error.isNoRoom)
        }
        #expect(CocoaError(.fileWriteOutOfSpace).isNoRoom && !CocoaError(.fileNoSuchFile).isNoRoom)
        #expect(files(folder).count == 3 && store.photos(of: hike.id) == [first])
        // What takes room can still go.
        try full.remove(first.id, of: hike.id)
        #expect(files(folder).isEmpty)
    }

    /// Cut off after the first step, the photo is gone and only its picture is left until the next start.
    @Test func whatIsLeftOfOneIsTidied() throws {
        let one = photo(1)
        _ = try store.add(one, picture: Data("a".utf8), to: hike.id)
        try FileManager.default.removeItem(at: folder.appending(path: "\(one.id)/about.json"))
        #expect(store.photos(of: hike.id).isEmpty)
        store.tidyPhotos()
        #expect(files(folder).isEmpty)
    }

    /// The hike comes again from the watch, which has walked on. It takes the place of the one here, whose photos stay.
    @Test func stayWhenMoreOfTheHikeComesFromTheWatch() throws {
        let one = photo(1)
        _ = try store.add(one, picture: Data("a".utf8), to: hike.id)
        var longer = hike
        longer.end(.init(at: 3000, distance: 2000))
        let lines = (0..<20).map { RawFormat.GPSLine(ts: 1000 + Double($0), lat: 45, lon: -83.5, hacc: 5, spd: 1) }
        try store.take(HikeCopy(longer, lines: lines))
        #expect(store.saved(hike.id)?.distance == 2000)
        // Each at its place on the new line, as in `PhotosOfAReplacedHikeTests`.
        #expect(store.photos(of: hike.id).map(\.id) == [one.id])
        #expect(try Data(contentsOf: store.picture(of: one.id, in: hike.id)) == Data("a".utf8))
    }

    @Test func areNotInWhatGoesToAnotherDevice() throws {
        let before = try JSONEncoder().encode(store.parcel(of: hike))
        _ = try store.add(photo(1), picture: Data("secret".utf8), to: hike.id)
        #expect(try JSONEncoder().encode(store.parcel(of: hike)).count == before.count)
    }
}
