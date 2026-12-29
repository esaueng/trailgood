import Foundation
import Synchronization
import Testing

@testable import TrailKit

/// Each path is on the map of all trails once, whoever uses it.
struct TrailLineTests {
    private static func hike(
        _ id: String, _ lines: [[Coordinate]], mayBePrivate: Bool = false, status: Hike.Access.Status = .noClosureListed
    ) -> Hike {
        var hike = Hike.withoutTrail(named: id)
        hike.id = id
        hike.lines = lines
        hike.mayBePrivate = mayBePrivate ? "no_public_owner_found" : nil
        hike.access.status = status
        return hike
    }

    private static func length(_ lines: [TrailLine]) -> Double {
        lines.reduce(0) { $0 + zip($1.points, $1.points.dropFirst()).reduce(0) { $0 + $1.0.distance(to: $1.1) } }
    }

    @Test func aSharedPathIsOneLineOfBothTrails() {
        let path = (0...4).map { at(Double($0) * 100, 0) }
        let a = Self.hike("a", [[at(-100, 100)] + path])
        // The other way round, and further on alone.
        let b = Self.hike("b", [path.reversed() + [at(0, -100)]])
        let lines = TrailLine.once([a, b])
        #expect(lines.map(\.trails) == [["a"], ["a", "b"], ["b"]])
        #expect(lines[1].points == path)
        #expect(abs(Self.length(lines) - 400 - 141.4 - 100) < 1)
        // Its own path twice, there and back.
        #expect(TrailLine.once([Self.hike("c", [path + path.reversed()])]).map(\.points) == [path])
    }

    @Test func oneThatMayBePrivateWins() {
        let path = [at(0, 0), at(100, 0), at(200, 0)]
        let sure = Self.hike("a", [path])
        let doubted = Self.hike("b", [Array(path.prefix(2))], mayBePrivate: true)
        for hikes in [[sure, doubted], [doubted, sure]] {
            let lines = TrailLine.once(hikes)
            #expect(lines.count == 2)
            #expect(lines.first { $0.trails.count == 2 }?.mayBePrivate == true)
            #expect(lines.first { $0.trails.count == 1 }?.mayBePrivate == false)
        }
    }

    /// The outlines of one path aren't the same for two trails, up to 20 m apart.
    @Test func theOutlineOfASharedPathIsThereOnce() {
        let long = Self.hike("a", [[at(0, 0), at(3000, 0)]])
        let other = Self.hike("b", [[at(500, 300), at(500, 12), at(1500, -8), at(2500, 12), at(2500, 400)]])
        let lines = TrailLine.outlines([long, other])
        // Its two ends stay, as far as the path that both use.
        #expect(lines.map(\.trails) == [["a"], ["b"], ["b"]])
        #expect(abs(Self.length(lines) - 3000 - 288 - 388) < 80)
        // One that crosses it stays whole, and so does one 40 m beside it.
        let crossing = Self.hike("c", [[at(1000, -500), at(1000, 500)]])
        let beside = Self.hike("d", [[at(0, 40), at(3000, 40)]])
        #expect(
            TrailLine.outlines([long, crossing, beside]).map(\.points) == [long, crossing, beside].flatMap(\.lines))
    }

    /// Of two on one path the one that says more to look out for is drawn, wherever it is in the list.
    @Test func ofTwoOutlinesTheMoreCarefulOneStays() {
        let line = [at(0, 0), at(2000, 0)]
        let (sure, doubted) = (Self.hike("a", [line]), Self.hike("b", [line], mayBePrivate: true))
        let closed = Self.hike("c", [line], status: .closed)
        #expect(TrailLine.outlines([sure, doubted]).map(\.trails) == [["b"]])
        #expect(TrailLine.outlines([sure, doubted, closed]).map(\.trails) == [["c"]])
    }

    @Test func aShortTrailIsMarkedAsOne() {
        let hikes = [
            Self.hike("a", [[at(0, 0), at(200, 0)], [at(0, 0), at(0, 250)]]),
            Self.hike("b", [[at(0, 5000), at(900, 5000)]]),
        ]
        #expect(TrailLine.outlines(hikes).map(\.isShort) == [true, true, false])
    }

    /// Of a trail with a closed part only that part is closed, on the map up close and from far out.
    @Test func onlyTheClosedPartIsClosed() {
        let path = (0...20).map { at(Double($0) * 100, 0) }
        var hike = Self.hike("a", [path], status: .partlyClosed)
        hike.sections = [
            Hike.Section(kind: .closed, lines: [Array(path[5...10])]),
            Hike.Section(kind: .reroute, lines: [Array(path[0...2])]),
        ]
        let other = Self.hike("b", [Array(path[8...12])])
        let exact = TrailLine.once([hike, other])
        #expect(abs(Self.length(exact.filter(\.isClosed)) - 500) < 1 && abs(Self.length(exact) - 2000) < 1)
        // Where both are, it is closed for whoever looks at the map.
        #expect(exact.filter(\.isClosed).map(\.trails) == [["a"], ["a", "b"]])
        let far = TrailLine.outlines([other, hike])
        #expect(abs(Self.length(far.filter(\.isClosed)) - 500) < 1 && abs(Self.length(far) - 2000) < 100)
        #expect(TrailLine.once([Self.hike("c", [path], status: .closed)]).allSatisfy { $0.isClosed })
        #expect(TrailLine.outlines([Self.hike("c", [path], status: .closed)]).allSatisfy { $0.isClosed })
    }

    /// A closure from another source has other points than the trail, a little beside it.
    @Test func aClosedPartWithOtherPointsHidesTheTrailUnderIt() {
        var hike = Self.hike("a", [[at(0, 0), at(2000, 0)]], status: .partlyClosed)
        hike.sections = [Hike.Section(kind: .closed, lines: [[at(505, 1), at(800, -1), at(1003, 1)]])]
        let lines = TrailLine.once([hike])
        #expect(abs(Self.length(lines.filter(\.isClosed)) - 498) < 2)
        #expect(lines.filter { !$0.isClosed }.count == 2)
        #expect(abs(Self.length(lines.filter { !$0.isClosed }) - 1502) < 25)
    }

    @Test func aHikeWithoutATrailShowsEachPathOnce() async throws {
        let path = [at(0, 0), at(500, 0), at(1000, 0)]
        let edition = try await Self.edition {
            $0.lines = ["a": path, "b": path + [at(1000, 500)], "c": [at(0, 900), at(0, 1500)]]
            $0.closed = ["a", "b"]
        }.edition
        let hike = try await edition.surroundings(of: at(0, 0)).hike(named: "", withTrails: true)
        #expect(hike.lines.map(\.count).sorted() == [2, 2, 3])
        #expect(hike.lines(.closed).map(\.count).sorted() == [2, 3])
    }

    // MARK: Up close

    private static func edition(
        _ change: (inout MadeUpEdition) -> Void
    ) async throws -> (edition: Edition, read: @Sendable () -> [String]) {
        let folder = try temporaryFolder()
        try MadeUpEdition.make(change).write(to: folder)
        var store = LibraryStore(
            root: try temporaryFolder().appending(path: "Trails"), bundle: folder, keys: [MadeUpEdition.key])
        let read = Counter()
        store.disk.willRead = { name in read.names.withLock { $0.append(name) } }
        let edition = try await Library(store: store, quick: Nowhere(), slow: Nowhere()).open(isHiking: false)
        return (edition, { read.names.withLock { names in names.filter { $0.hasPrefix("trails-") } } })
    }

    private final class Counter: Sendable { let names = Mutex<[String]>([]) }

    /// The tile of the map that a place is in.
    private static func tile(_ place: Coordinate, _ zoom: Int) -> (x: Int, y: Int) {
        let (size, sine) = (exp2(Double(zoom)), sin(place.latitude * .pi / 180))
        return (
            Int((place.longitude / 360 + 0.5) * size),
            Int((0.5 - log((1 + sine) / (1 - sine)) / (4 * .pi)) * size)
        )
    }

    @Test func upCloseTheLinesAreExact() async throws {
        let exact = (0...10).map { at(Double($0) * 30, $0.isMultiple(of: 2) ? 9 : -9) }
        let (edition, read) = try await Self.edition {
            // The outlines are 9 m beside them, as in the catalog.
            $0.lines = ["a": exact, "b": exact, "c": [at(200_000, 0), at(201_000, 0)]]
            $0.outlines = ["a": [exact[0], exact[10]], "b": [exact[0], exact[9], exact[10]]]
        }
        #expect(edition.hikes.first { $0.id == "a" }?.lines[0].count == 2)
        #expect(read().isEmpty)
        for zoom in [11, 14] {
            let (x, y) = Self.tile(exact[5], zoom)
            let lines = edition.upClose.lines(inTile: x, y, zoom: zoom)
            #expect(lines.allSatisfy { $0.trails == ["a", "b"] })
            let points = lines.flatMap(\.points)
            #expect(!points.isEmpty && points.allSatisfy { point in exact.contains { $0.distance(to: point) < 0.2 } })
        }
        #expect(
            edition.upClose.lines(inTile: Self.tile(exact[5], 11).x, Self.tile(exact[5], 11).y, zoom: 11).count == 1)
        // Only the region that is there, and once for all tiles in a square.
        #expect(read().count <= 2 && read().allSatisfy { $0.contains("east") })
        let (x, y) = Self.tile(at(100_000, 0), 12)
        #expect(edition.upClose.lines(inTile: x, y, zoom: 12).isEmpty)
        #expect(edition.upClose.lines(inTile: 0, 0, zoom: 5).isEmpty)
    }

    /// Better a line 10 m beside the path than none.
    @Test func withoutTheExactLinesTheOutlinesStay() async throws {
        let (edition, _) = try await Self.edition { $0.lines = ["a": [at(0, 0), at(300, 0)]] }
        let file = edition.index.regions[0].trails
        try FileManager.default.removeItem(at: #require(edition.store.url(of: file)))
        let (x, y) = Self.tile(at(100, 0), 12)
        #expect(edition.upClose.lines(inTile: x, y, zoom: 12).first?.trails == ["a"])
    }
}
