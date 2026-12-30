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

    /// Of a trail that is closed somewhere, and nobody can say where, no part looks like one without a closure.
    @Test func aClosedPartThatCantBePlacedIsOnAllOfTheTrail() {
        let path = (0...20).map { at(Double($0) * 100, 0) }
        var hike = Self.hike("a", [path], status: .partlyClosed)
        let other = Self.hike("b", [Array(path[8...20]) + [at(2000, 900)]])
        for lines in [TrailLine.once([hike, other]), TrailLine.outlines([other, hike])] {
            #expect(abs(Self.length(lines.filter { $0.closure == .somewhere }) - 2000) < 1)
            #expect(lines.allSatisfy { !$0.isClosed && ($0.closure == .somewhere) == $0.trails.contains("a") })
        }
        // One part has a place and another hasn't.
        hike.access.isPlaced = false
        hike.sections = [Hike.Section(kind: .closed, lines: [Array(path[5...10])])]
        for lines in [TrailLine.once([hike, other]), TrailLine.outlines([other, hike])] {
            #expect(abs(Self.length(lines.filter(\.isClosed)) - 500) < 30)
            #expect(abs(Self.length(lines.filter { $0.closure == .somewhere }) - 1500) < 30)
        }
    }

    /// Up close what is known of a path comes from all trails on it, whichever of them a search has found.
    @Test func upCloseASearchDoesntChangeWhatIsKnownOfAPath() {
        let path = (0...20).map { at(Double($0) * 100, 0) }
        let found = Self.hike("found", [path + [at(2000, 1000)]])
        let closed = Self.hike("closed", [Array(path[0...5])], status: .closed)
        var partly = Self.hike("partly", [Array(path[8...12]) + [at(1200, 700)]], status: .partlyClosed)
        // With other points than the path has, as from another source.
        partly.sections = [Hike.Section(kind: .closed, lines: [[at(810, 1), at(1000, -1), at(1190, 1)]])]
        let unplaced = Self.hike("unplaced", [Array(path[15...20])], status: .partlyClosed)
        let lines = TrailLine.once([found, closed, partly, unplaced]).filter { $0.trails.contains("found") }
        #expect(abs(Self.length(lines) - 3000) < 30)
        #expect(abs(Self.length(lines.filter(\.isClosed)) - 500 - 380) < 50)
        #expect(abs(Self.length(lines.filter { $0.closure == .somewhere }) - 500) < 30)
    }

    /// From far out two trails side by side can't be told from two on one path. What is near a trail says nothing of it.
    @Test func aTrailBesideAClosedOneIsNotClosed() async throws {
        let edition = try await Self.edition {
            $0.lines = ["a": [at(0, 0), at(200, 0)], "b": [at(0, 15), at(200, 15)]]
            $0.closed = ["b"]
            $0.land = ["b": "no_public_owner_found"]
        }.edition
        let chosen = edition.outlinesOnce(of: ["a"])
        #expect(chosen.map(\.trails) == [["a"]])
        #expect(chosen.allSatisfy { $0.closure == .noneListed && !$0.mayBePrivate })
        let other = edition.outlinesOnce(of: ["b"])
        #expect(other.map(\.trails) == [["b"]] && other.allSatisfy { $0.isClosed && $0.mayBePrivate })
    }

    /// Two that share only so much can't be told by nearness, and what a trail says itself needs no such guess.
    @Test func aShortClosedPartOfItsOwnIsInTheOutlines() {
        var hike = Self.hike("a", [[at(0, 0), at(1000, 0)]], status: .partlyClosed)
        hike.sections = [Hike.Section(kind: .closed, lines: [[at(500, 8), at(540, 8)]])]
        let beside = Self.hike("b", [[at(0, 5), at(1000, 5)]])
        for hikes in [[hike], [hike, beside], [beside, hike]] {
            let closed = TrailLine.outlines(hikes).filter(\.isClosed)
            #expect(closed.map(\.trails) == [["a"]] && abs(Self.length(closed) - 40) < 1)
        }
    }

    /// The page of a trail and a hike on it draw the trail over all lines on its path, so they have to know of these.
    @Test func whatOthersSayIsClosedIsKnownOnATrail() async throws {
        let path = (0...20).map { at(Double($0) * 100, 0) }
        let (edition, _) = try await Self.edition {
            $0.lines = ["a": path, "b": Array(path[3...7]) + [at(700, 800)], "c": [at(0, 500), at(900, 500)]]
            $0.closed = ["b", "c"]
        }
        let hike = try #require(try await edition.hike("a"))
        let closed = await edition.closedByOthers(on: hike)
        #expect(closed == [Array(path[3...7])])
        // One that is closed itself is all red already.
        let other = try #require(try await edition.hike("b"))
        #expect(await edition.closedByOthers(on: other).isEmpty)
        // A route over it can't be walked, and shows the same part.
        let plan = try await edition.network(along: path).plan(
            Route(name: "", savedAt: 0, line: path))
        #expect(!plan.isReady)
        let length = plan.closed.flatMap { zip($0, $0.dropFirst()) }.reduce(0) { $0 + $1.0.distance(to: $1.1) }
        #expect(abs(length - 400) < 10)
    }

    /// A map that shows nothing of a trail before it knows all that is closed there has to be told when nobody can say.
    @Test func whatOthersSayIsNotKnownWhenTheyCantBeRead() async throws {
        let path = (0...20).map { at(Double($0) * 100, 0) }
        func made() async throws -> Edition {
            try await Self.edition {
                $0.lines = ["a": path, "b": Array(path[3...7]) + [at(700, 800)], "c": [at(0, 9000), at(900, 9000)]]
                $0.closed = ["b"]
            }.edition
        }
        let whole = try await made()
        let hike = try #require(try await whole.hike("a"))
        let away = try #require(try await whole.hike("c"))
        #expect(try await whole.everythingClosedByOthers(on: hike) == [Array(path[3...7])])
        // Another one, as the first has them in memory now.
        let edition = try await made()
        for region in edition.index.regions {
            try FileManager.default.removeItem(at: #require(edition.store.url(of: region.trails)))
        }
        await #expect(throws: (any Error).self) { try await edition.everythingClosedByOthers(on: hike) }
        // Nothing around this one is closed, so nothing has to be read.
        #expect(try await edition.everythingClosedByOthers(on: away).isEmpty)
    }

    /// A hike from the iPhone can have begun on older trails than those of the watch. What the watch knows is closed on its trail
    /// is closed on it too, unless the hike is known to be from newer ones.
    @Test func aHikeFromAnOlderEditionGetsTheClosuresOfItsTrail() async throws {
        let path = (0...20).map { at(Double($0) * 100, 0) }
        func made(_ change: (inout MadeUpEdition) -> Void) async throws -> Edition {
            try await Self.edition {
                ($0.lines, $0.number) = (["a": path, "b": [at(0, 5000), at(900, 5000)]], 5)
                change(&$0)
            }.edition
        }
        let hike = try #require(try await made { _ in }.hike("a"))
        let partly = try await made { $0.closedParts = ["a": [Array(path[3...7])]] }
        for older in [4, nil] {
            let new = try #require(partly.withClosures(hike, from: older))
            #expect(new.lines(.closed) == [Array(path[3...7])])
            #expect(new.lines == hike.lines && new.access.status == .partlyClosed && !new.isShut)
            // It has it now, so nothing is said twice.
            #expect(partly.withClosures(new, from: older) == nil)
            #expect(await partly.closedByOthers(on: new, from: older).isEmpty)
        }
        for same in [5, 6] { #expect(partly.withClosures(hike, from: same) == nil) }

        let closed = try await made { $0.closed = ["a"] }
        #expect(closed.withClosures(hike, from: 4)?.access.status == .closed)
        #expect(closed.withClosures(hike, from: 6) == nil)
        // A part, and nobody can say which.
        let somewhere = try #require(try await made { $0.closedParts = ["a": []] }.withClosures(hike, from: 4))
        #expect(somewhere.hasUnplacedClosure && somewhere.lines(.closed).isEmpty)

        // What was closed when it began stays closed, also where this edition has nothing of it.
        var began = hike
        (began.access.status, began.access.isPlaced) = (.partlyClosed, true)
        began.sections = [Hike.Section(kind: .closed, lines: [Array(path[12...14])])]
        #expect(try await made { _ in }.withClosures(began, from: 4) == nil)
        let both = try #require(partly.withClosures(began, from: 4))
        #expect(both.lines(.closed) == [Array(path[12...14]), Array(path[3...7])] && !both.isShut)
        // Nor does a place that is known make up for one that isn't.
        began.access.isPlaced = false
        #expect(partly.withClosures(began, from: 4)?.hasUnplacedClosure == true)
        #expect(partly.withClosures(.withoutTrail(named: ""), from: nil) == nil)
    }

    /// A route has the id of the trail it is mostly on. That one can be closed since it began, as any other.
    @Test func aRouteFromAnOlderEditionGetsTheClosuresOfItsMainTrail() async throws {
        let path = (0...20).map { at(Double($0) * 100, 0) }
        func made(_ closed: Set<String>, _ number: Int) async throws -> Edition {
            try await Self.edition {
                ($0.lines, $0.closed, $0.number) = (["a": path, "b": [at(0, 5000), at(900, 5000)]], closed, number)
            }.edition
        }
        let plan = try await made([], 4).network(along: path).plan(
            Route(name: "", savedAt: 0, line: Array(path[2...9])))
        #expect(plan.isReady && plan.hike.id == "a" && plan.hike.route != nil)
        let edition = try await made(["a"], 5)
        for older in [4, nil] {
            let closed = await edition.closedByOthers(on: plan.hike, from: older)
            let length = closed.reduce(0) { $0 + Route.length(of: $1) }
            #expect(length > 690, "\(length)")
        }
        #expect(await edition.closedByOthers(on: plan.hike, from: 6).isEmpty)
    }

    /// What the hike says itself isn't said twice.
    @Test func itsOwnClosedPartIsntAmongThoseOfOthers() {
        let path = (0...20).map { at(Double($0) * 100, 0) }
        var hike = Self.hike("a", [path], status: .partlyClosed)
        hike.sections = [Hike.Section(kind: .closed, lines: [Array(path[2...5])])]
        let other = Self.hike("b", [Array(path[2...10])], status: .closed)
        let parts = TrailLine.closed(on: hike, by: [other])
        #expect(parts.count == 1 && abs(parts[0][0].distance(to: path[5])) < 10 && parts[0].last == path[10])
        var partly = Self.hike("c", [path], status: .partlyClosed)
        partly.sections = [Hike.Section(kind: .closed, lines: [[at(1405, 1), at(1595, -1)]])]
        let own = TrailLine.closed(on: Self.hike("d", [path]), by: [partly])
        #expect(own.count == 1 && own[0].allSatisfy { $0.distance(to: at(1500, 0)) < 110 })
    }

    /// Whichever trails come and go on the path, and which way they walk it.
    @Test func aClosedPartWithOtherPointsStaysWherePiecesAreShort() {
        let path = (0...30).map { at(Double($0) * 10, 0) }
        var hike = Self.hike("a", [path], status: .partlyClosed)
        hike.sections = [Hike.Section(kind: .closed, lines: [[at(100, 1), at(160, 1)]])]
        // Every 10 m another trail is on the path.
        let others = stride(from: 0, to: 30, by: 2).map { Self.hike("b\($0)", [[path[$0 + 1], path[$0]]]) }
        for hikes in [[hike] + others, others + [hike]] {
            let lines = TrailLine.once(hikes)
            #expect(abs(Self.length(lines.filter(\.isClosed)) - 60) < 8)
            #expect(abs(Self.length(lines) - 300) < 8)
        }
        // The others that share it know it too, and it is one part for them.
        let along = Self.hike("c", [path])
        let parts = TrailLine.closed(on: along, by: [hike] + others)
        #expect(parts.count == 1 && parts.allSatisfy { abs($0[0].distance(to: $0[$0.count - 1]) - 60) < 8 })
        // Its own closure isn't said once more.
        var own = along
        own.access.status = .partlyClosed
        own.sections = [Hike.Section(kind: .closed, lines: [Array(path[9...17])])]
        #expect(TrailLine.closed(on: own, by: [hike] + others).isEmpty)
    }

    /// Trails that only cross it aren't closed, however many there are, and don't take its place.
    @Test func aClosedPartIsOnlyLeftOutWhereATrailIsClosedInstead() {
        var hike = Self.hike("a", [[at(0, 0), at(300, 0)]], status: .partlyClosed)
        hike.sections = [Hike.Section(kind: .closed, lines: [[at(100, 500), at(160, 500)]])]
        let others = (0...13).map { index in
            Self.hike("b\(index)", [[at(98 + Double(index) * 5, 470), at(98 + Double(index) * 5, 530)]])
        }
        let closed = TrailLine.once([hike] + others).filter(\.isClosed)
        #expect(closed.map(\.trails) == [["a"]] && abs(Self.length(closed) - 60) < 1)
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
