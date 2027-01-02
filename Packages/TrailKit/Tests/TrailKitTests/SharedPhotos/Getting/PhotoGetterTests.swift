import Foundation
import Synchronization
import Testing

@testable import TrailKit

/// The service in memory, which does wrong whatever a test wants.
final class FakePhotoBox: PhotoListBox {
    struct State {
        var list = Data()
        var pictures: [ListedPhoto.ID: Data] = [:]
        var asked: [String] = []
        /// What happens to those requests.
        var problems: [String: RouteBoxProblem] = [:]
    }
    let state = Mutex(State())
    let onPicture = Mutex<(@Sendable (ListedPhoto.ID) async -> Void)?>(nil)
    var asked: [String] { state.withLock(\.asked) }
    func forget() { state.withLock { $0.asked = [] } }

    private func ask(_ what: String) throws(RouteBoxProblem) {
        let problem = state.withLock { state in
            state.asked.append(what)
            return state.problems[what]
        }
        if let problem { throw problem }
        if Task.isCancelled { throw .notNow }
    }
    func list() async throws(RouteBoxProblem) -> Data {
        try ask("list")
        return state.withLock(\.list)
    }
    func picture(of photo: ListedPhoto) async throws(RouteBoxProblem) -> Data {
        await onPicture.withLock { $0 }?(photo.id)
        try ask("picture \(Int(photo.id, radix: 16)!)")
        guard let data = state.withLock({ $0.pictures[photo.id] }) else { throw .refused }
        return data
    }
    func report(_ id: ListedPhoto.ID, for reason: String) async throws(RouteBoxProblem) {
        try ask("report \(Int(id, radix: 16)!) \(reason)")
    }
}

struct PhotoGetterTests {
    private let folder: URL
    private let shelf: PhotoShelf
    private let box = FakePhotoBox()
    private let getter: PhotoGetter
    private let north = PhotoGetter.Wish(regions: ["north"]) { $0.split(separator: "-").first.map(String.init) }
    private let both = PhotoGetter.Wish(regions: ["north", "south"]) { $0.split(separator: "-").first.map(String.init) }

    init() throws {
        folder = try temporaryFolder().appending(path: "Photos", directoryHint: .isDirectory)
        shelf = PhotoShelf(folder: folder)
        getter = PhotoGetter(shelf: shelf, box: box)
    }

    /// Photos 1, 2, … on these trails.
    private func offer(_ trails: [String], number: Int = 1) throws {
        let pictures = try trails.indices.map { try drawnPicture(Double($0 % 20) / 20) }
        let list = try photoList(
            trails.enumerated().map { photoEntry(photoID($0 + 1), $1, of: pictures[$0]) }, number: number)
        box.state.withLock { state in
            state.list = list
            for (index, picture) in pictures.enumerated() { state.pictures[photoID(index + 1)] = picture }
        }
    }

    /// - Returns: What is here at the end, by number, and how often it has changed.
    @discardableResult
    private func run(
        _ wish: PhotoGetter.Wish?, _ way: @escaping @Sendable () async -> PhotoGetter.Way = { .wifi }
    ) async -> (here: [Int], bytes: Int, changes: Int, problem: RouteBoxProblem?) {
        let seen = Mutex<(here: [Int], bytes: Int, changes: Int)>(([], 0, 0))
        let problem = await getter.run(wish, way: way) { photos, bytes in
            seen.withLock { $0 = (photos.map { Int($0.id, radix: 16)! }, bytes, $0.changes + 1) }
        }
        let end = seen.withLock { $0 }
        return (end.here, end.bytes, end.changes, problem)
    }

    /// A list that has to be asked for again.
    private func makeOld() throws {
        try FileManager.default.setAttributes(
            [.modificationDate: Date.now.addingTimeInterval(-90_000)],
            ofItemAtPath: folder.appending(path: "list.json").path)
    }

    /// Whatever somebody looks at, the service sees the same.
    @Test func getsWholeRegionsInTheOrderOfTheList() async throws {
        try offer(["north-b", "south-a", "north-a", "north-b"])
        #expect(await run(north).here == [1, 3, 4])
        #expect(box.asked == ["list", "picture 1", "picture 3", "picture 4"])
        box.forget()
        #expect(await run(north).here == [1, 3, 4])
        #expect(box.asked.isEmpty)
        // Another map comes, and goes.
        #expect(await run(both).here == [1, 2, 3, 4])
        #expect(box.asked == ["picture 2"])
        let less = await run(north)
        #expect(less.here == [1, 3, 4])
        #expect(!FileManager.default.fileExists(atPath: folder.path + "/Pictures/\(photoID(2))"))
        #expect(shelf.here(try shelf.wanted(in: both.regions, region: both.region)).count == 3)
    }

    @Test func picturesOnlyComeOverWiFi() async throws {
        try offer(["north-a", "north-a"])
        #expect(await run(north) { .none }.here.isEmpty)
        #expect(box.asked.isEmpty)
        #expect(await run(north) { .anything }.here.isEmpty)
        #expect(box.asked == ["list"])
        // The Wi-Fi is gone after the first one.
        let box = box
        #expect(await run(north) { box.asked.count < 2 ? .wifi : .anything }.here == [1])
        #expect(box.asked == ["list", "picture 1"])
    }

    @Test func withoutAMapNothingIsAskedFor() async throws {
        try offer(["north-a"])
        let none = PhotoGetter.Wish(regions: []) { _ in "north" }
        #expect(await run(none).here.isEmpty && box.asked.isEmpty)
    }

    @Test func whatIsOffTheListIsDeleted() async throws {
        try offer(["north-a", "north-a", "north-a"])
        await run(north)
        try offer(["north-a"], number: 2)
        box.forget()
        // Not before the day is over.
        #expect(await run(north).here == [1, 2, 3])
        try makeOld()
        #expect(await run(north) { .anything }.here == [1])
        #expect(box.asked == ["list"])
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path + "/Pictures").count == 1)
    }

    /// So the service stops all of it at once: with a newer list that is empty.
    @Test func anEmptyListDeletesAll() async throws {
        try offer(["north-a", "north-b"])
        #expect(await run(north).here == [1, 2])
        try makeOld()
        try offer([], number: 2)
        let end = await run(north)
        #expect(end.here.isEmpty && end.problem == nil)
        #expect(shelf.here(try shelf.wanted(in: north.regions, region: north.region)).isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path + "/Pictures").isEmpty)
    }

    @Test func turnedOffNothingIsLeft() async throws {
        try offer(["north-a"])
        await run(north)
        try shelf.report(photoID(9), for: "other")
        box.forget()
        // Also without a connection. What was reported still has to leave.
        let off = await run(nil) { .none }
        #expect(off.here.isEmpty && off.bytes == 0 && shelf.bytes() == 0 && box.asked.isEmpty)
        await run(nil)
        #expect(box.asked == ["report 9 other"])
    }

    @Test func aReportWaitsForAConnection() async throws {
        try offer(["north-a", "north-a"])
        await run(north)
        try shelf.report(photoID(1), for: "person")
        box.forget()
        box.state.withLock { $0.problems["report 1 person"] = .noConnection }
        let away = await run(north)
        #expect(away.here == [2] && away.problem == .noConnection && box.asked == ["report 1 person"])
        box.state.withLock { $0.problems = [:] }
        #expect(await run(north) { .anything }.problem == nil)
        #expect(try shelf.reports.isEmpty)
        // Not again, and it never comes back.
        try makeOld()
        box.forget()
        #expect(await run(north).here == [2])
        #expect(box.asked == ["list"])
    }

    @Test func aWrongPictureIsNotUsedAndNotAskedForAgain() async throws {
        try offer(["north-a", "north-a", "north-a"])
        box.state.withLock {
            $0.pictures[photoID(1)] = $0.pictures[photoID(3)]
            $0.pictures[photoID(2)] = nil
        }
        #expect(await run(north).here == [3])
        box.forget()
        #expect(await run(north).here == [3])
        #expect(box.asked.isEmpty)
        // Another list, another try.
        try offer(["north-a", "north-a", "north-a"], number: 2)
        try makeOld()
        #expect(await run(north).here == [1, 2, 3])
    }

    @Test func givesUpWhenTheServiceIsDown() async throws {
        try offer(Array(repeating: "north-a", count: 10))
        box.state.withLock { state in for i in 2...10 { state.problems["picture \(i)"] = .notNow } }
        #expect(await run(north).here == [1])
        #expect(box.asked == ["list", "picture 1", "picture 2", "picture 3", "picture 4"])
    }

    /// A hike begins: nothing more is asked for, and what comes at the last moment isn't used.
    @Test func stopsAtOnce() async throws {
        try offer(Array(repeating: "north-a", count: 5))
        let getter = getter
        box.onPicture.withLock { $0 = { if $0 == photoID(2) { getter.stop() } } }
        #expect(await run(north).here == [1])
        #expect(box.asked == ["list", "picture 1", "picture 2"])
        box.onPicture.withLock { $0 = nil }
        #expect(await run(north).here == [1, 2, 3, 4, 5])
    }

    @Test func leavesRoomForAHike() async throws {
        try offer(["north-a"])
        var full = shelf
        full.space = FreeSpace { _ in FreeSpace.kept + 10 }
        await PhotoGetter(shelf: full, box: box).run(north, way: { .wifi }) { _, _ in }
        #expect(box.asked == ["list"])
    }

    /// They show up by and by, and not one after the other.
    @Test func tellsNowAndThen() async throws {
        try offer(Array(repeating: "north-a", count: 45))
        let all = await run(north)
        #expect(all.here.count == 45 && all.changes == 5)
    }
}
