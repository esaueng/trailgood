import Foundation
import Synchronization
import Testing
import WaterKit

@testable import TrailKit

/// A longer recording of a hike comes from the watch, and the hike here has photos already.
struct PhotosOfAReplacedHikeTests {
    private struct Stop: Error {}

    private var store: HikeStore
    private static let start = 1_766_000_000.0
    /// Where somebody turns around, the distance leaves out the last steps both ways, m.
    private static let turn = 25.0

    init() throws { store = HikeStore(root: try temporaryFolder()) }

    // MARK: Hikes

    /// East at 1.25 m/s with a fix every 2 s, and back again when it is longer than 800 s.
    private func lines(until: Double, north: Double = 0, by speed: Double = 1.25) -> [RawFormat.GPSLine] {
        stride(from: 0, through: until, by: 2).map { second in
            let place = at((second <= 800 ? second : 1600 - second) * speed, north)
            return RawFormat.GPSLine(
                ts: Self.start + second, lat: place.latitude, lon: place.longitude, hacc: 5, spd: speed)
        }
    }

    private func copy(_ lines: [RawFormat.GPSLine], as id: UUID = UUID()) -> HikeCopy {
        var recording = HikeRecording(id: id, hike: testHike([[at(0, 0), at(9000, 0)]]), startedAt: Self.start)
        recording.beginStretch(by: .watch, after: 0)
        let tracker = store.tracker(of: HikeCopy(recording, lines: lines), on: TrailGraph(lines: []))
        recording.end(tracker.end(at: lines.last?.ts ?? Self.start), fixes: lines.count)
        return HikeCopy(recording, lines: lines)
    }

    private func photo(_ time: Double?, near place: Coordinate? = nil, of hike: HikeRecording.ID) throws -> HikePhoto {
        let times = try #require(store.times(of: hike)?.times)
        let takenAt = time.map { Self.start + $0 }
        return HikePhoto(PhotoFacts(takenAt: takenAt, place: place), on: times, addedAt: 0)
    }

    private func add(_ photo: HikePhoto, to hike: HikeRecording.ID) throws {
        #expect(try store.add(photo, picture: Data(photo.id.uuidString.utf8), to: hike) == .added(photo))
    }

    private func now(_ photo: HikePhoto, of hike: HikeRecording.ID) -> HikePhoto? {
        store.photos(of: hike).first { $0.id == photo.id }
    }

    private func files(_ folder: URL) -> [String] {
        (FileManager.default.enumerator(atPath: folder.path)?.allObjects as? [String] ?? []).sorted()
    }

    private func setRights(_ rights: Int, of folder: URL) throws {
        try FileManager.default.setAttributes([.posixPermissions: rights], ofItemAtPath: folder.path)
    }

    // MARK: Their places

    @Test func getTheirPlacesOnTheNewOne() throws {
        let short = copy(lines(until: 800))
        let hike = short.recording.id
        try store.take(short)
        let timed = try photo(400, of: hike)
        let located = try photo(nil, near: at(400, 10), of: hike)
        let after = try photo(1000, of: hike)
        for photo in [timed, located, after] { try add(photo, to: hike) }
        #expect(timed.spot?.isOnce == true && located.spot?.isOnce == true && after.spot == nil)

        try store.take(copy(lines(until: 1600), as: hike))
        // By its time it was still on the way out.
        let spot = try #require(now(timed, of: hike)?.spot)
        #expect(abs(spot.along - 500) < 8 && spot.isOnce)
        // Nobody knows any more on which way this one was taken.
        let either = try #require(now(located, of: hike)?.spot)
        #expect(abs(either.along - 400) < 8 && !either.isOnce)
        // The first recording ended before this one.
        let late = try #require(now(after, of: hike)?.spot)
        #expect(abs(late.along - 1250) < Self.turn && late.place.distance(to: at(750, 0)) < 8, "\(late)")
        #expect(store.photos(of: hike).map(\.id) == [located, timed, after].map(\.id))
        #expect(files(store.root.appending(path: "Next")).isEmpty)
    }

    /// The watch had another GPS, so its line is a little beside the old one.
    @Test func lieOnTheLineThatIsDrawn() throws {
        let old = copy(lines(until: 800))
        let hike = old.recording.id
        try store.take(old)
        for photo in [try photo(200, of: hike), try photo(nil, near: at(600, 0), of: hike)] { try add(photo, to: hike) }
        try store.take(copy(lines(until: 1600, north: 30), as: hike))
        let line = try store.lines(of: #require(store.saved(hike)))
        #expect(store.photos(of: hike).count == 2)
        for photo in store.photos(of: hike) {
            let place = try #require(photo.spot?.place)
            #expect(abs(place.distance(to: at(0, 30)) - place.distance(to: at(0, 0))) < 30)
            #expect(line.joined().map { $0.distance(to: place) }.min() ?? 99 < 3, "\(photo)")
        }
    }

    /// An iPhone that was left in the car says nothing against the watch. What a photo says of itself does.
    @Test func whatTheOldRecordingSaidIsNoPlaceOfTheirOwn() throws {
        let old = copy(lines(until: 800, by: 0.3))
        let hike = old.recording.id
        try store.take(old)
        let timed = try photo(780, of: hike)
        let wrong = try photo(780, near: at(10, 0), of: hike)
        #expect(timed.spot?.isByTime == true)
        for photo in [timed, wrong] { try add(photo, to: hike) }
        try store.take(copy(lines(until: 1600), as: hike))
        #expect(abs((now(timed, of: hike)?.spot?.along ?? 0) - 975) < 15)

        // Its clock was off, and it was taken near the start.
        let second = copy(lines(until: 800))
        try store.take(second)
        let own = try photo(700, near: at(20, 0), of: second.recording.id)
        #expect(own.spot?.isByTime == false)
        try add(own, to: second.recording.id)
        try store.take(copy(lines(until: 1600), as: second.recording.id))
        #expect(abs((now(own, of: second.recording.id)?.spot?.along ?? 999) - 20) < 8)
    }

    /// A friend took it far away, or its clock was off. Its own location said so, and that isn't kept.
    @Test func aTimeThatIsWrongNeverGivesAPlace() throws {
        let short = copy(lines(until: 800))
        let hike = short.recording.id
        try store.take(short)
        let far = try photo(400, near: at(0, 30_000), of: hike)
        let near = try photo(700, near: at(20, 0), of: hike)
        // Its time was after the end, so nothing spoke against it yet.
        let later = try photo(1000, near: at(20, 0), of: hike)
        #expect(far.takenAt == nil && far.spot == nil && near.takenAt == nil && near.spot != nil)
        #expect(later.takenAt != nil && later.spot?.isByTime == false)
        for photo in [far, near, later] { try add(photo, to: hike) }

        try store.take(copy(lines(until: 1600), as: hike))
        #expect(now(far, of: hike) == far)
        for photo in [near, later] {
            let now = try #require(now(photo, of: hike))
            #expect(now.takenAt == nil && abs((now.spot?.along ?? 999) - 20) < 8, "\(now)")
        }
        // This one doesn't come by there, and the time still says nothing.
        try store.take(copy(lines(until: 1700, north: 200), as: hike))
        #expect(store.photos(of: hike).count == 3)
        #expect(store.photos(of: hike).allSatisfy { $0.spot == nil && $0.takenAt == nil })
    }

    /// The new recording has no GPS for that time, and its line comes by the old place at another one.
    @Test func aPlaceByTimeIsNoneWhereTheNewOneKnowsNoTime() throws {
        let short = copy(lines(until: 800))
        let hike = short.recording.id
        try store.take(short)
        let timed = try photo(400, of: hike)
        #expect(timed.spot?.isByTime == true)
        try add(timed, to: hike)
        let all = lines(until: 1600)
        try store.take(copy(all.filter { !(200...1100).contains($0.ts - Self.start) }, as: hike))
        let times = try #require(store.times(of: hike)?.times)
        #expect(times.spot(near: at(500, 0)) != nil)
        let unknown = try #require(now(timed, of: hike))
        #expect(unknown.spot == nil && unknown.takenAt == timed.takenAt)
        // One that knows it gives it a place again.
        try store.take(copy(lines(until: 1800), as: hike))
        #expect(abs((now(timed, of: hike)?.spot?.along ?? 0) - 500) < 8)
    }

    /// As the file from the watch does it.
    @Test func alsoWithTheFileFromTheWatch() throws {
        var recording = HikeRecording(hike: testHike(), startedAt: Self.start)
        recording.beginStretch(by: .watch, after: 0)
        let all = lines(until: 1600)
        func ended(_ lines: [RawFormat.GPSLine]) -> HikeCopy {
            var copy = HikeCopy(recording, lines: lines)
            copy.recording.end(.init(at: lines.last?.ts ?? 0, distance: copy.walked(after: 0)), fixes: lines.count)
            return copy
        }
        try store.take(ended(Array(all.prefix(401))))
        let after = try photo(1000, of: recording.id)
        try add(after, to: recording.id)
        #expect(after.spot == nil)
        let watch = HikeStore(root: try temporaryFolder())
        try watch.take(ended(all))
        #expect(try store.receive(watch.parcel(of: #require(watch.saved(recording.id)))))
        #expect(abs((now(after, of: recording.id)?.spot?.along ?? 0) - 1250) < Self.turn)
    }

    /// The one that was on its way in has its place on the old recording.
    @Test func oneOnItsWayInNeedsAPlaceOnTheNewOne() throws {
        let short = copy(lines(until: 800))
        let hike = short.recording.id
        try store.take(short)
        let old = try #require(store.times(of: hike))
        let after = try photo(1000, of: hike)
        try store.take(copy(lines(until: 1600), as: hike))
        #expect(try store.add(after, picture: Data("a".utf8), to: hike, on: old.version) == .hikeIsAnother)
        #expect(store.photos(of: hike).isEmpty)
        let new = try #require(store.times(of: hike))
        #expect(new.version != old.version)
        let placed = try photo(1000, of: hike)
        #expect(placed.spot != nil)
        #expect(try store.add(placed, picture: Data("a".utf8), to: hike, on: new.version) == .added(placed))
    }

    /// A hike that was over goes on here, so nothing takes its place.
    @Test func getTheirPlacesOnceAHikeThatWentOnIsOver() throws {
        let short = copy(lines(until: 800))
        let hike = short.recording.id
        try store.take(short)
        let after = try photo(1000, of: hike)
        try add(after, to: hike)
        var open = short.recording
        (open.endedAt, open.distance) = (nil, nil)
        try store.save(open)
        let writer = try store.writer(for: open)
        for line in lines(until: 1600).dropFirst(401) { writer.append(line) }
        #expect(writer.flushAndWait())
        // Not before it is over.
        try store.placePhotos(of: hike)
        #expect(now(after, of: hike) == after)
        try store.close(open)
        try store.placePhotos(of: hike)
        #expect(abs((now(after, of: hike)?.spot?.along ?? 0) - 1250) < Self.turn)
    }

    // MARK: Cut off

    /// The app is closed before any change of the disk. The hike is as it was or as it is to be, and its photos are too. What is left
    /// beside it goes at the next start, and with the hike.
    @Test func cutOffAnywhereNothingIsHalfThereOrStays() throws {
        enum Next: CaseIterable { case start, delete, deleteAll, photo }
        var (left, isDone) = (0, false)
        for last in 0..<60 where !isDone {
            for next in Next.allCases {
                var cut = HikeStore(root: try temporaryFolder())
                let here = try PhotosOfAReplacedHikeTests(cut)
                let short = copy(lines(until: 800))
                let hike = short.recording.id
                try cut.take(short)
                let after = try here.photo(1000, of: hike)
                try here.add(after, to: hike)
                let done = Mutex(0)
                // Not even what tidies up runs any more then.
                cut.disk.willChange = {
                    if done.withLock({
                        $0 += 1
                        return $0 > last
                    }) {
                        throw Stop()
                    }
                }
                isDone = (try? cut.take(copy(lines(until: 1600), as: hike))) != nil && done.withLock { $0 } <= last

                let store = here.store
                let isNew = try #require(store.saved(hike)?.endedAt) > Self.start + 800
                #expect(here.now(after, of: hike).map { $0.spot != nil } == isNew)
                #expect(try Data(contentsOf: store.picture(of: after.id, in: hike)) == Data(after.id.uuidString.utf8))
                let rest = store.root.appending(path: "Next")
                if !files(rest).isEmpty { left += 1 }
                switch next {
                case .start: #expect(store.tidyReplacements().isEmpty)
                case .delete: try store.delete(#require(store.saved(hike)))
                case .deleteAll: #expect(store.deleteAll() == ([hike], []))
                case .photo: try store.remove(after.id, of: hike)
                }
                #expect(files(rest).isEmpty, "\(next) after \(last)")
                #expect(store.photos(of: hike).count == (next == .start ? 1 : 0))
                if next == .start { #expect(store.all().count == 1) }
            }
        }
        #expect(isDone && left > 20, "\(left)")
    }

    private init(_ store: HikeStore) throws { self.store = store }

    /// A hike that had never been here has nothing but what was to be its folder.
    @Test func deletingAllTakesAlsoWhatNeverGotItsFolder() throws {
        let rest = store.root.appending(path: "Next/\(UUID())")
        try FileManager.default.createDirectory(at: rest, withIntermediateDirectories: true)
        try Data("a".utf8).write(to: rest.appending(path: "gps.jsonl.gz"))
        #expect(store.deleteAll() == ([], []))
        #expect(files(store.root.appending(path: "Next")).isEmpty)
    }

    /// Nobody is told that a hike is gone while its walk and its photos are still there.
    @Test func deletingFailsWhenWhatIsLeftCannotGo() throws {
        let short = copy(lines(until: 20))
        let hike = short.recording.id
        try store.take(short)
        let next = store.root.appending(path: "Next")
        let rest = next.appending(path: hike.uuidString)
        try FileManager.default.createDirectory(at: rest, withIntermediateDirectories: true)
        try Data("a".utf8).write(to: rest.appending(path: "hike.json"))
        // Nothing in it can be removed, and then not even be seen.
        for rights in [0o500, 0o000] {
            try setRights(rights, of: next)
            defer { try? setRights(0o700, of: next) }
            #expect(throws: (any Error).self) { try store.delete(short.recording) }
            #expect(store.deleteAll() == ([], [hike]))
            #expect(store.saved(hike) != nil)
        }
        try store.delete(short.recording)
        #expect(files(next).isEmpty && store.saved(hike) == nil)
    }

    /// The folder is there, but can't be read now. Without its photos nothing may take its place.
    @Test(arguments: ["", "Photos"]) func aFolderThatCannotBeReadStays(name: String) throws {
        let short = copy(lines(until: 800))
        let hike = short.recording.id
        try store.take(short)
        let one = try photo(400, of: hike)
        try add(one, to: hike)
        let folder = store.folder(of: short.recording)
        let closed = name.isEmpty ? folder : folder.appending(path: name)
        let before = files(folder)
        // Files in it can still be opened by their names.
        try setRights(0o300, of: closed)
        defer { try? setRights(0o700, of: closed) }
        #expect(throws: (any Error).self) { try store.take(copy(lines(until: 1600), as: hike)) }
        try setRights(0o700, of: closed)
        #expect(files(folder) == before && store.photos(of: hike) == [one])
        #expect(store.saved(hike)?.endedAt == Self.start + 800)
        #expect(files(store.root.appending(path: "Next")).isEmpty)
        // And once it can be read it works.
        try store.take(copy(lines(until: 1600), as: hike))
        #expect(store.photos(of: hike).map(\.id) == [one.id] && store.saved(hike)?.endedAt == Self.start + 1600)
    }
}
