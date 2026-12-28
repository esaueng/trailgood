import Foundation
import Synchronization
import Testing

@testable import TrailKit

/// Stops the disk at one change, and at every one after it.
final class PowerCut: Sendable {
    private let left: Mutex<Int>
    private let error: any Error & Sendable
    var hasCome: Bool { left.withLock { $0 < 0 } }

    init(after changes: Int, _ error: any Error & Sendable = CocoaError(.userCancelled)) {
        left = Mutex(changes)
        self.error = error
    }

    var disk: Disk {
        Disk {
            try self.left.withLock { left in
                left -= left < 0 ? 0 : 1
                if left < 0 { throw self.error }
            }
        }
    }
}

/// What a hiker does, cut off at every single change to the disk in turn.
struct PowerCutTests {
    /// Of the edition and of the map of the east, which of the two there are.
    private struct Seen: Hashable, CustomStringConvertible {
        var edition: Int
        var map: Int?
        var description: String { "edition \(edition), map \(map.map(String.init) ?? "none")" }
    }

    private static let first = Result { try MadeUpEdition.make() }
    private static let second = Result {
        try MadeUpEdition.make {
            $0.number = 2
            $0.closed = ["a"]
            $0.hikes["west"] = ["c", "d"]
            $0.maps["east"] = 2
        }
    }

    private static func library(_ phone: Phone, _ disk: Disk = Disk()) -> Library {
        var store = phone.store
        (store.disk, store.pieceSize) = (disk, 1000)
        return Library(store: store, quick: phone.server, slow: phone.server)
    }

    /// Checks that everything there is is whole, and says which it is.
    private static func look(at library: Library, _ edition: Edition) async throws -> Seen {
        try edition.check()
        #expect(edition.hikes.map(\.id) == (edition.number == 1 ? ["a", "b", "c"] : ["a", "b", "c", "d"]))
        #expect(edition.hikes[0].access.status == (edition.number == 1 ? .noClosureListed : .closed))
        #expect(try Data(contentsOf: #require(edition.overview)) == Data("coarse map".utf8))
        guard let files = await library.map(of: "east")?.files else { return Seen(edition: edition.number) }
        let maps = [try first.get(), try second.get()].map {
            [$0.files[$0.name("basemap-east")]!, $0.files[$0.name("terrain-east")]!]
        }
        let here = [try Data(contentsOf: files.basemap), try Data(contentsOf: files.terrain)]
        // Never one file of the old map with one of the new.
        let map = try #require(maps.firstIndex(of: here))
        return Seen(edition: edition.number, map: map + 1)
    }

    /// Goes through `story` with the power cut after 0, 1, 2 … changes, until it gets to its end. Each time the phone
    /// must then have the state from before or from after, and get on from there.
    private func cut(
        before: Seen, after: Seen, _ prepare: (Phone) async throws -> Void,
        _ story: (Phone, Disk) async throws -> Void
    ) async throws {
        var seen: Set<Seen> = []
        for changes in 0..<500 {
            let phone = try Phone(try Self.first.get())
            try await prepare(phone)
            let cut = PowerCut(after: changes)
            try? await story(phone, cut.disk)
            let library = Self.library(phone)
            let edition = try await library.open(isHiking: false)
            // What was asked for goes on by itself.
            phone.server.set { $0.isOffline = true }
            var now = try await Self.look(at: library, edition)
            #expect([before.edition, after.edition].contains(now.edition), "\(changes): \(now)")
            #expect([before.map, after.map].contains(now.map), "\(changes): \(now)")
            _ = await library.rest()
            phone.server.set { $0.isOffline = false }
            seen.insert(now)
            // From there everything still works, and nothing is left over.
            let newest = try Self.second.get()
            phone.server.set { $0.edition = newest }
            let again = Self.library(phone)
            _ = try await again.open(isHiking: false)
            _ = try await again.update()
            try await again.getMap(of: "east", onCellular: true)
            _ = await again.rest()
            let last = Self.library(phone)
            now = try await Self.look(at: last, last.open(isHiking: false))
            #expect(now == Seen(edition: 2, map: 2), "\(changes)")
            #expect(phone.files("parts").isEmpty, "\(changes)")
            // Four that every edition has, two regions and one map.
            #expect(phone.files("files").count == 8, "\(changes): \(phone.files("files"))")
            #expect(phone.files("").filter { $0.hasSuffix(".new") }.isEmpty, "\(changes)")
            if !cut.hasCome {
                #expect(seen.contains(before) && seen.contains(after) && changes > 1)
                return
            }
        }
        Issue.record("It never ended")
    }

    private func getFirstMap(_ phone: Phone) async throws {
        let library = Self.library(phone)
        _ = try await library.open(isHiking: false)
        try await library.getMap(of: "east", onCellular: true)
        _ = await library.rest()
        let newest = try Self.second.get()
        phone.server.set { $0.edition = newest }
    }

    @Test func duringAnUpdate() async throws {
        try await cut(before: Seen(edition: 1, map: 1), after: Seen(edition: 2, map: 1), getFirstMap) { phone, disk in
            let library = Self.library(phone, disk)
            _ = try await library.open(isHiking: false)
            _ = try await library.update()
        }
    }

    @Test func duringAHikeAndAtItsEnd() async throws {
        try await cut(before: Seen(edition: 1, map: 1), after: Seen(edition: 2, map: 1), getFirstMap) { phone, disk in
            let library = Self.library(phone, disk)
            _ = try await library.open(isHiking: false)
            await library.hikeBegan(in: ["east"])
            _ = try? await library.getUpdate()
            #expect(await library.edition?.number == 1)
            await library.hikeEnded()
        }
    }

    @Test func whileANewerMapWaitsForTheEndOfAHike() async throws {
        try await cut(before: Seen(edition: 2, map: 1), after: Seen(edition: 2, map: 2)) { phone in
            try await getFirstMap(phone)
            let library = Self.library(phone)
            _ = try await library.open(isHiking: false)
            _ = try await library.update()
        } _: { phone, disk in
            let library = Self.library(phone, disk)
            _ = try await library.open(isHiking: false)
            await library.hikeBegan(in: ["east"])
            try? await library.getMap(of: "east", onCellular: true)
            await library.hikeEnded()
            _ = await library.rest()
        }
    }

    @Test func whileTheFirstMapComes() async throws {
        try await cut(before: Seen(edition: 1), after: Seen(edition: 1, map: 1), { _ in }) { phone, disk in
            let library = Self.library(phone, disk)
            _ = try await library.open(isHiking: false)
            try await library.getMap(of: "east", onCellular: true)
            _ = await library.rest()
        }
    }

    @Test func whileAMapIsDeleted() async throws {
        try await cut(before: Seen(edition: 1, map: 1), after: Seen(edition: 1), getFirstMap) { phone, disk in
            let library = Self.library(phone, disk)
            _ = try await library.open(isHiking: false)
            try await library.deleteMap(of: "east")
        }
    }

    /// The phone gets full, wherever that happens. The app goes on with what it had, and says why.
    @Test func whenThePhoneIsFull() async throws {
        for changes in 0..<500 {
            let phone = try Phone(try Self.first.get())
            try await getFirstMap(phone)
            let full = PowerCut(after: changes, POSIXError(.ENOSPC))
            let library = Self.library(phone, full.disk)
            var edition = try await library.open(isHiking: false)
            var problem: LibraryProblem?
            do { _ = try await library.update() } catch { problem = error }
            edition = try #require(await library.edition)
            let now = try await Self.look(at: library, edition)
            #expect(now == Seen(edition: problem == nil ? 2 : 1, map: 1), "\(changes)")
            guard full.hasCome else { return }
            if case .noSpace = problem {} else if problem != nil { Issue.record("\(changes): \(problem!)") }
        }
    }
}
