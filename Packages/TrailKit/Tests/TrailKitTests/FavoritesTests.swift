import Foundation
import Synchronization
import Testing

@testable import TrailKit

struct FavoritesTests {
    private let folder = URL.temporaryDirectory.appending(path: "Favorites-\(UUID())", directoryHint: .isDirectory)
    private var file: URL { folder.appending(path: "trails.json") }

    /// Each one gets its star a second after the one before.
    private func store() -> Favorites {
        let seconds = Mutex(1000.0)
        var store = Favorites(folder: folder)
        store.now = { seconds.withLock { $0 += 1; return $0 } }
        return store
    }

    @Test func theLastOneIsFirst() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = store()
        #expect(store.all.isEmpty)
        for id in ["a", "b", "c"] { try store.add(.trail(id)) }
        #expect(store.all == [.trail("c"), .trail("b"), .trail("a")])
        // It has one already, so it stays where it is.
        try store.add(.trail("a"))
        #expect(store.all == [.trail("c"), .trail("b"), .trail("a")])
        // Also for the next time the app opens.
        #expect(Favorites(folder: folder).all == [.trail("c"), .trail("b"), .trail("a")])
    }

    @Test func removesOnlyThatOne() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = store()
        for id in ["a", "b", "c"] { try store.add(.trail(id)) }
        try store.remove(.trail("b"))
        try store.remove(.trail("never starred"))
        #expect(store.all == [.trail("c"), .trail("a")])
        try store.add(.trail("b"))
        #expect(store.all == [.trail("b"), .trail("c"), .trail("a")])
    }

    @Test func trailsAndRoutesAreOneList() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let (store, loop, way) = (store(), UUID(), UUID())
        for favorite in [.route(loop), .trail("a"), .route(way), .trail("b")] as [Favorite] { try store.add(favorite) }
        #expect(store.all == [.trail("b"), .route(way), .trail("a"), .route(loop)])
        try store.add(.route(loop))
        try store.remove(.route(way))
        // A trail is never taken for a route, whatever it is called.
        try store.remove(.trail(loop.uuidString))
        #expect(Favorites(folder: folder).all == [.trail("b"), .trail("a"), .route(loop)])
    }

    /// What was kept for later before there were stars.
    @Test func whatWasKeptIsAFavorite() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(#"{"version":1,"trails":[{"id":"a","at":1},{"id":"b","at":2}]}"#.utf8).write(to: file)
        #expect(store().all == [.trail("b"), .trail("a")])
        let route = UUID()
        try store().add(.route(route))
        #expect(store().all == [.route(route), .trail("b"), .trail("a")])
    }

    @Test func aFullPhoneLosesNothing() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        var store = store()
        try store.add(.trail("a"))
        store.disk.willWrite = { throw CocoaError(.fileWriteOutOfSpace) }
        #expect(throws: CocoaError.self) { try store.add(.trail("b")) }
        #expect(store.all == [.trail("a")])
    }

    @Test func leavesTheFileOfANewerAppAlone() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for newer in [#"{"version":2,"trails":[{"id":"a","at":1}]}"#, #"{"version":2,"lists":[]}"#] {
            try Data(newer.utf8).write(to: file)
            #expect(store().all.isEmpty)
            #expect(throws: Favorites.Problem.self) { try store().add(.trail("b")) }
            #expect(try Data(contentsOf: file) == Data(newer.utf8))
        }
    }

    /// One damaged entry, or a whole list, doesn't take the rest along, also when the file is written again.
    @Test func keepsWhatIsNotDamaged() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let route = UUID()
        try Data(
            #"{"version":1,"trails":[{"id":"a","at":1},{"id":7},{"id":"b","at":2}],"routes":[{"id":"no","at":3},{"id":"\#(route)","at":4}]}"#
                .utf8
        ).write(to: file)
        #expect(store().all == [.route(route), .trail("b"), .trail("a")])
        try store().add(.trail("c"))
        #expect(store().all == [.trail("c"), .route(route), .trail("b"), .trail("a")])
        try Data(#"{"version":1,"trails":[{"id":"a","at":1}],"routes":"none"}"#.utf8).write(to: file)
        #expect(store().all == [.trail("a")])
    }

    @Test func beginsAgainAfterADamagedFile() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("not a list".utf8).write(to: file)
        #expect(store().all.isEmpty)
        try store().add(.trail("a"))
        #expect(store().all == [.trail("a")])
    }
}
