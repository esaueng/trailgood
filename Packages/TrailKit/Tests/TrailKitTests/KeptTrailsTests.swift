import Foundation
import Synchronization
import Testing

@testable import TrailKit

struct KeptTrailsTests {
    private let folder = URL.temporaryDirectory.appending(path: "Kept-\(UUID())", directoryHint: .isDirectory)
    private var file: URL { folder.appending(path: "trails.json") }

    /// Each trail is kept a second after the one before.
    private func store() -> KeptTrails {
        let seconds = Mutex(1000.0)
        var store = KeptTrails(folder: folder)
        store.now = { seconds.withLock { $0 += 1; return $0 } }
        return store
    }

    @Test func theLastOneIsFirst() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = store()
        #expect(store.all.isEmpty)
        for id in ["a", "b", "c"] { try store.keep(id) }
        #expect(store.all == ["c", "b", "a"])
        // Kept already, so it stays where it is.
        try store.keep("a")
        #expect(store.all == ["c", "b", "a"])
        // Also for the next time the app opens.
        #expect(KeptTrails(folder: folder).all == ["c", "b", "a"])
    }

    @Test func removesOnlyThatOne() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = store()
        for id in ["a", "b", "c"] { try store.keep(id) }
        try store.remove("b")
        try store.remove("never kept")
        #expect(store.all == ["c", "a"])
        try store.keep("b")
        #expect(store.all == ["b", "c", "a"])
    }

    @Test func aFullPhoneLosesNothing() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        var store = store()
        try store.keep("a")
        store.disk.willWrite = { throw CocoaError(.fileWriteOutOfSpace) }
        #expect(throws: CocoaError.self) { try store.keep("b") }
        #expect(store.all == ["a"])
    }

    @Test func leavesTheFileOfANewerAppAlone() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for newer in [#"{"version":2,"trails":[{"id":"a","at":1}]}"#, #"{"version":2,"lists":[]}"#] {
            try Data(newer.utf8).write(to: file)
            #expect(store().all.isEmpty)
            #expect(throws: KeptTrails.Problem.self) { try store().keep("b") }
            #expect(try Data(contentsOf: file) == Data(newer.utf8))
        }
    }

    @Test func beginsAgainAfterADamagedFile() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("not a list".utf8).write(to: file)
        #expect(store().all.isEmpty)
        try store().keep("a")
        #expect(store().all == ["a"])
    }
}
