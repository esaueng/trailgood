import Foundation
import Testing
import TrailKit

/// The system between the iPhone and a watch, and what the watch app does with what comes.
@MainActor
final class FakeFiles: WatchFiles {
    var folder: URL?
    var context: [String: Any] = [:]
    var onTheWay: [(file: URL, kind: ToWatch.Kind, id: String)] = []
    var sent: [ToWatch.Kind] = []
    /// What each was sent as.
    var ids: [String] = []

    init() throws { folder = try temporaryFolder() }

    func send(_ file: URL, as kind: ToWatch.Kind, id: String) {
        ids.append(id)
        onTheWay.append((file, kind, id))
        sent.append(kind)
    }
    func takeBack(_ kind: ToWatch.Kind, id: String?) {
        onTheWay.removeAll { $0.kind == kind && (id == nil || $0.id == id) }
    }
    func isSending(_ kind: ToWatch.Kind, id: String?) -> Bool {
        onTheWay.contains { $0.kind == kind && (id == nil || $0.id == id) }
    }
}

/// Has no maps.
private struct NoMaps: MapSource {
    func getWatchMap(_ hash: String, to place: URL) async throws { throw CancellationError() }
    func stopWatchMap() async {}
}

func temporaryFolder() throws -> URL {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return folder
}

private let line = [Coordinate(latitude: 45, longitude: -84), Coordinate(latitude: 45.01, longitude: -84)]

@MainActor
struct ToWatchTests {
    private let files: FakeFiles
    private let routes: RouteStore
    private let favorites: Favorites
    private let onWatch: OwnListStore
    private let toWatch: ToWatch

    init() throws {
        let folder = try temporaryFolder()
        (routes, favorites) = (RouteStore(root: folder.appending(path: "Routes")), Favorites(folder: folder))
        onWatch = OwnListStore(root: try temporaryFolder())
        files = try FakeFiles()
        let (routes, favorites) = (routes, favorites)
        toWatch = ToWatch(files: files, maps: NoMaps()) { try OwnList(routes: routes, favorites: favorites) }
        try say()
    }

    /// As the watch app does, in one context with what it says about its trails.
    private func say() throws {
        files.context = ["edition": 1, "files": [String](), HikeLink.own: try onWatch.held().word.message]
    }

    private func arrive() async throws {
        let last = files.onTheWay.popLast()
        let (file, kind, _) = try #require(last)
        let copy = try temporaryFolder().appending(path: "copy")
        try FileManager.default.copyItem(at: file, to: copy)
        try onWatch.keep(parcel: copy)
        await toWatch.isDone(with: file, kind, hasFailed: false)
        onWatch.takeNew()
        try say()
        await toWatch.look()
    }

    @Test func aRouteAndItsStarGoOver() async throws {
        await toWatch.ownListHasChanged()
        #expect(files.sent.isEmpty && toWatch.hasOwnList == true)
        let route = Route(name: "Mine", savedAt: 1, line: line)
        try routes.save(route)
        try favorites.add(.route(route.id))
        await toWatch.ownListHasChanged()
        #expect(files.sent == [.own] && toWatch.hasOwnList == false)
        try await arrive()
        #expect(try onWatch.held().list == OwnList(routes: [route], favorites: [.route(route.id)]))
        #expect(files.sent == [.own] && toWatch.hasOwnList == true)
        try routes.delete(route)
        try favorites.remove(.route(route.id))
        await toWatch.ownListHasChanged()
        try await arrive()
        #expect(try onWatch.held().list.isEmpty && files.sent == [.own, .own])
    }

    /// Each only takes back its own: new closures on their way must not go because a star was given.
    @Test func aRouteDoesNotTakeBackTheTrails() async throws {
        let trails = try temporaryFolder().appending(path: "trails.parcel")
        files.onTheWay = [(trails, .edition, "7")]
        for name in ["One", "Two"] {
            try routes.save(Route(name: name, savedAt: 1, line: line))
            await toWatch.ownListHasChanged()
        }
        #expect(files.onTheWay.map(\.kind) == [.edition, .own] && files.sent == [.own, .own])
    }

    /// One that failed is sent again, and what isn't ours changes nothing.
    @Test func eachFileGoesBackToTheOneThatSentIt() async throws {
        try routes.save(Route(name: "One", savedAt: 1, line: line))
        await toWatch.ownListHasChanged()
        let first = files.onTheWay.removeLast().file
        await toWatch.isDone(with: first, nil, hasFailed: true)
        #expect(files.sent.count == 1)
        await toWatch.isDone(with: first, .own, hasFailed: true)
        #expect(files.sent.count == 2)
        #expect(
            ToWatch.Kind(ToWatch.Kind.own.metadata("")) == .own
                && ToWatch.Kind(ToWatch.Kind.edition.metadata("7")) == .edition)
        #expect(ToWatch.Kind(nil) == nil && ToWatch.Kind(["later": true]) == nil)
        // The names that go over the air, and that an app already out there knows.
        #expect(ToWatch.Kind.edition.rawValue == HikeLink.edition && ToWatch.Kind.own.rawValue == HikeLink.own)
        #expect(ToWatch.Kind.map.rawValue == HikeLink.map)
        let map = ToWatch.Kind.map.metadata("ab")
        #expect(ToWatch.Kind.map.fits(map, id: "ab") && ToWatch.Kind.map.fits(map, id: nil))
        #expect(!ToWatch.Kind.map.fits(map, id: "cd") && !ToWatch.Kind.own.fits(map, id: nil))
    }

    /// What has stopped the watch app isn't sent for ever, but once more to the next build of it.
    @Test func whatTheWatchHasLeftAsideWaits() async throws {
        try routes.save(Route(name: "One", savedAt: 1, line: line))
        await toWatch.ownListHasChanged()
        let sent = files.onTheWay.removeLast()
        let state = try #require(files.ids.last)
        #expect(!state.isEmpty)
        let before = files.context
        files.context[HikeLink.aside] = AsideWord([.init(.own, state)]).message
        await toWatch.isDone(with: sent.file, sent.kind, hasFailed: false)
        for _ in 0..<3 { await toWatch.look() }
        #expect(files.sent == [.own] && toWatch.hasOwnList == false)
        files.context = before
        for _ in 0..<3 { await toWatch.look() }
        #expect(files.sent == [.own, .own])
    }

    /// An older watch app says nothing about a list, and what it says about its trails is still read.
    @Test func anOlderWatchAppGetsItOnce() async throws {
        files.context = ["edition": 1, "files": [String]()]
        try routes.save(Route(name: "One", savedAt: 1, line: line))
        await toWatch.ownListHasChanged()
        let sent = files.onTheWay.removeLast()
        await toWatch.isDone(with: sent.file, sent.kind, hasFailed: false)
        for _ in 0..<3 { await toWatch.look() }
        #expect(files.sent == [.own] && toWatch.hasOwnList == nil)
    }
}
