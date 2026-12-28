import CryptoKit
import Foundation
import Testing

@testable import TrailKit

/// How long things take with the real data, and whether GitHub does what we count on. Not run unless asked for, and the
/// times only mean something in a release build:
///
///     export TRAILGOOD_DATA=~/trailgood-data/out          # what `python -m trailgood build` makes
///     export TRAILGOOD_EDITION=~/trailgood-data/edition   # what `python -m trailgood.appfiles lay-out` makes
///     export TRAILGOOD_KEY=...                            # base64, for an edition with another key than the app's
///     swift test -c release -Xswiftc -enable-testing --filter MeasureTests
private func setting(_ name: String) -> String? { ProcessInfo.processInfo.environment["TRAILGOOD_\(name)"] }
private let dataFolder = setting("DATA").map { URL(filePath: $0, directoryHint: .isDirectory) }
private let editionFolder = setting("EDITION").map { URL(filePath: $0, directoryHint: .isDirectory) }

@Suite(.serialized) struct MeasureTests {
    @discardableResult
    private static func time<T>(_ what: String, _ work: () throws -> T) rethrows -> T {
        let clock = ContinuousClock()
        let start = clock.now
        let result = try work()
        let took = (clock.now - start) / .milliseconds(1)
        print("MEASURED \(what): \(took.formatted(.number.precision(.fractionLength(1)))) ms")
        return result
    }

    private static var keys: [SigningKey] {
        setting("KEY").flatMap { SigningKey(id: "throwaway", base64: $0) }.map { [$0] } ?? SigningKey.builtIn
    }

    /// Before an edition with new heights goes out.
    @Test(.enabled(if: editionFolder != nil, "set TRAILGOOD_EDITION")) func anEditionClimbsAsItSays() async throws {
        let store = LibraryStore(root: try temporaryFolder(), bundle: editionFolder, keys: Self.keys)
        let walks = try await walksWithTheirClimb(in: Edition(try #require(store.bundledIndex), in: store))
        print("MEASURED \(walks) walks climb as much as their heights")
        #expect(walks > 1000)
    }

    /// The whole state: what the app does when it opens, and in a list.
    @Test(.enabled(if: editionFolder != nil, "set TRAILGOOD_EDITION")) func anEdition() async throws {
        let folder = try #require(editionFolder)
        // As if it came with the app.
        let store = LibraryStore(root: try temporaryFolder(), bundle: folder, keys: Self.keys)
        let index = try #require(store.bundledIndex)
        var edition: Edition?
        for _ in 0..<3 { edition = try Self.time("open the edition") { try Edition(index, in: store) } }
        let state = try #require(edition)
        let points = state.hikes.reduce(0) { $0 + $1.lines.reduce(0) { $0 + $1.count } }
        print("MEASURED \(state.hikes.count) hikes, \(points) points in outline, closures read \(state.closuresRead)")
        try Self.time("check all of it, as before it is used") { try state.check() }
        for search in ["pathway", "north country", "zzz"] {
            let found = Self.time("search for \(search)") {
                state.hikes.filter {
                    $0.name.localizedStandardContains(search) || $0.place.localizedStandardContains(search)
                }
            }
            print("MEASURED   \(found.count) found")
        }
        let here = Coordinate(latitude: 42.6, longitude: -83.6)
        Self.time("how far away each is, and the nearest first") {
            _ = state.hikes.map { ($0.id, $0.distance(from: here)) }.sorted { $0.1 < $1.1 }
        }
        for region in state.regions.sorted(by: { $0.hikes > $1.hikes }).prefix(3) {
            let clock = ContinuousClock()
            var start = clock.now
            let hikes = try await state.hikes(in: region.id)
            print("MEASURED \(region.id), read \(hikes.count) hikes: \(clock.now - start)")
            start = clock.now
            _ = try await state.hikes(in: region.id)
            print("MEASURED \(region.id), again: \(clock.now - start)")
            let network = Self.time("\(region.id), join") { TrailNetwork(hikes: hikes) }
            print("MEASURED   \(network.graph.edges.count) edges, \(Int(network.graph.length / 1609)) mi")
            let biggest = try #require(hikes.max { $0.trailMiles < $1.trailMiles })
            Self.time("\(biggest.id), \(Int(biggest.trailMiles)) mi alone") { _ = TrailGraph(hike: biggest) }
            let usual = hikes.sorted { $0.trailMiles < $1.trailMiles }[hikes.count / 2]
            start = clock.now
            let around = try await state.network(around: usual)
            let regions = Set(around.hikes.compactMap(\.region)).count
            print(
                "MEASURED around \(usual.id): \(around.hikes.count) hikes of \(regions) regions, \(clock.now - start)")
        }
    }

    /// The same digest before and after a change says that every region is still joined to the last digit. It takes a list
    /// of regions, so that several can run at once.
    @Test(.enabled(if: dataFolder != nil && setting("DIGEST") != nil, "set TRAILGOOD_DATA and TRAILGOOD_DIGEST"))
    func digests() throws {
        let only = setting("DIGEST") ?? ""
        for id in only.split(separator: ",") {
            let url = try #require(dataFolder).appending(path: "\(id)/hikes.geojson")
            var hikes = try JSONDecoder().decode(HikeCollection.self, from: Data(contentsOf: url)).features.map(\.hike)
            let closures = try JSONDecoder().decode(
                SectionCollection.self,
                from: Data(contentsOf: try #require(dataFolder).appending(path: "\(id)/closures.geojson")))
            let sections = Dictionary(grouping: closures.features, by: \.properties.hike)
            for i in hikes.indices { hikes[i].sections = sections[hikes[i].id, default: []].map(\.section) }
            let graphs = [TrailNetwork(hikes: hikes).graph] + hikes.map { TrailGraph(hike: $0) }
            var hash = SHA256()
            for graph in graphs {
                for edge in graph.edges {
                    hash.update(data: Data("\(edge.from) \(edge.to) \(edge.isClosed) \(edge.owners)".utf8))
                    for (point, along) in zip(edge.points, edge.along) {
                        withUnsafeBytes(of: (point.latitude, point.longitude, along)) { hash.update(bufferPointer: $0) }
                    }
                }
            }
            print("DIGEST \(id) \(graphs[0].edges.count) \(hash.finalize().hex)")
        }
    }

    /// GitHub sends each piece on to its own host, knows byte ranges, and a download goes on where it broke off. With a
    /// file that is there for anyone: name, size and hash from its release page.
    @Test(.enabled(if: setting("ONLINE") != nil, "set TRAILGOOD_ONLINE to release/file:bytes:sha256"))
    func aRealDownload() async throws {
        let parts = try #require(setting("ONLINE")).split(separator: ":").map(String.init)
        let (path, bytes) = (parts[0].split(separator: "/").map(String.init), try #require(Int(parts[1])))
        let file = AppFile(name: path[1], bytes: bytes, sha256: parts[2])
        let store = LibraryStore(root: try temporaryFolder(), bundle: nil, keys: [])
        try store.prepare()
        let base = WebSource.base.deletingLastPathComponent().appending(path: path[0], directoryHint: .isDirectory)
        let fetch = FileFetch(file: file, owner: "test", pieceSize: store.pieceSize)
        let source = WebSource(.foreground, base: base, parts: store.parts)
        source.setMost(3)
        defer { source.invalidate() }
        let (progress, tell) = AsyncStream.makeStream(of: Int.self)
        let half = Task { try await fetch.run(in: store, from: source) { tell.yield($0) } }
        for await received in progress where received > bytes * 2 / 3 { break }
        half.cancel()
        await #expect(throws: CancellationError.self) { try await half.value }
        let before = fetch.received(in: store)
        #expect(before > 0 && before < bytes)
        let clock = ContinuousClock()
        let start = clock.now
        try await fetch.run(in: store, from: source) { _ in }
        print(
            "MEASURED broke off at \(before / 1_000_000) of \(bytes / 1_000_000) MB, the rest in \(clock.now - start)")
        #expect(store.url(of: file) != nil && store.disk.contents(of: store.parts).isEmpty)
    }
}
