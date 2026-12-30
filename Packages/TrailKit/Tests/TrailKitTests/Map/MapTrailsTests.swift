import Foundation
import Synchronization
import Testing

@testable import TrailKit

struct MapTrailsTests {
    private static func hike(
        _ id: String, _ lines: [[Coordinate]], mayBePrivate: Bool = false, status: Hike.Access.Status = .noClosureListed
    ) -> Hike {
        var hike = Hike.withoutTrail(named: id)
        (hike.id, hike.lines, hike.access.status) = (id, lines, status)
        hike.mayBePrivate = mayBePrivate ? "no_public_owner_found" : nil
        return hike
    }

    private static func map(_ hikes: [Hike], step: Double = 0) -> MapTrails {
        MapTrails(
            TrailLine.once(hikes), places: Dictionary(uniqueKeysWithValues: hikes.enumerated().map { ($1.id, $0) }),
            step: step)
    }

    /// m, in the numbers of the map.
    private static func length(_ map: MapTrails, _ line: MapTrails.Line) -> Double {
        let points = line.pieces.flatMap { piece in
            let piece = map.pieces[Int(piece)]
            return map.points[Int(piece.points.lowerBound)..<Int(piece.points.upperBound)]
                .map { WorldPoint(x: Double($0.x) / MapTrails.world, y: Double($0.y) / MapTrails.world).coordinate }
        }
        return zip(points, points.dropFirst()).reduce(0) { $0 + $1.0.distance(to: $1.1) }
    }

    @Test func whatGoesOnIsOneLine() {
        // Three trails one after the other, one of them drawn the other way. A fourth is elsewhere.
        let map = Self.map([
            Self.hike("a", [[at(0, 0), at(100, 0)]]), Self.hike("b", [[at(200, 0), at(100, 0)]]),
            Self.hike("c", [[at(200, 0), at(300, 50)]]), Self.hike("d", [[at(0, 900), at(100, 900)]]),
        ])
        #expect(map.lines.map(\.look) == [.noneListed, .noneListed])
        #expect(map.lines.map(\.pieces.count) == [3, 1])
        #expect(abs(Self.length(map, map.lines[0]) - 311.8) < 1)
        // Each piece begins where the last one ends, on the map and along the line.
        for (piece, next) in zip(map.pieces[0..<2], map.pieces[1..<3]) {
            #expect(map.points[Int(piece.points.upperBound) - 1] == map.points[Int(next.points.lowerBound)])
            #expect(next.start > piece.start)
        }
        #expect(map.pieces.map { Array(map.trails(of: $0)) } == [[0], [1], [2], [3]])
    }

    /// Every trail in full, however they meet.
    @Test func nothingIsLostAndNothingIsTwice() {
        let middle = at(0, 0)
        let ways = (0..<7).map { turn in
            (0...120).map { at(cos(Double(turn)) * Double($0) * 9, sin(Double(turn)) * Double($0) * 9) }
        }
        let round = [middle, at(5000, 0), at(5000, 500), middle]
        let map = Self.map(ways.enumerated().map { Self.hike("\($0)", [$1]) } + [Self.hike("round", [round])])
        let whole = map.lines.reduce(0) { $0 + Self.length(map, $1) }
        let wanted = 7 * 1080.0 + zip(round, round.dropFirst()).reduce(0) { $0 + $1.0.distance(to: $1.1) }
        #expect(abs(whole - wanted) < 5)
        #expect(map.lines.count == 4)
        #expect(map.pieces.allSatisfy { $0.points.count >= 2 && $0.points.count <= 49 })
    }

    @Test func aClosureIsNeverPartOfAnotherLine() {
        let map = Self.map([
            Self.hike("a", [[at(0, 0), at(100, 0)]]),
            Self.hike("b", [[at(100, 0), at(200, 0)]], status: .closed),
            Self.hike("c", [[at(200, 0), at(300, 0)]], mayBePrivate: true),
            Self.hike("d", [[at(300, 0), at(400, 0)]], status: .partlyClosed),
            // A closure says more than that it may be private.
            Self.hike("e", [[at(400, 0), at(500, 0)]], mayBePrivate: true, status: .closed),
        ])
        #expect(map.lines.map(\.look) == [.noneListed, .closed, .mayBePrivate, .somewhereClosed, .closed])
        #expect(map.lines.allSatisfy { abs(Self.length(map, $0) - 100) < 0.5 })
    }

    @Test func fromFarAwayItHasFewerPoints() {
        let line = (0...1000).map { at(Double($0) * 10, $0.isMultiple(of: 2) ? 3 : 0) }
        let hikes = [Self.hike("a", [line]), Self.hike("b", [[at(0, 9000), at(20, 9000)]])]
        let (near, far) = (Self.map(hikes), Self.map(hikes, step: 130))
        #expect(near.points.count > 1000 && near.lines.count == 2)
        #expect((60...100).contains(far.points.count))
        // What is much shorter than a step is left out. The rest still goes from end to end.
        #expect(far.lines.count == 1)
        #expect(far.points.first == MapTrails.point(WorldPoint(line[0])))
        #expect(far.points.last == MapTrails.point(WorldPoint(line[1000])))
        #expect(far.bytes < near.bytes / 5)
    }

    @Test func aPlaceKnowsItsTrails() {
        let shared = [at(0, 0), at(500, 0), at(1000, 0)]
        let map = Self.map([
            Self.hike("a", [shared]), Self.hike("b", [shared + [at(1000, 1000)]]),
            Self.hike("c", [[at(0, 40), at(1000, 40)]]),
        ])
        let across = MapTrails.earth * cos(at(0, 0).latitude * .pi / 180)
        let found = map.trails(by: WorldPoint(at(250, 10)), within: 50 / across)
        #expect(found.map(\.trail) == [0, 1, 2])
        #expect(found.map { ($0.distance * across).rounded() } == [10, 10, 30])
        #expect(map.trails(by: WorldPoint(at(250, 10)), within: 15 / across).map(\.trail) == [0, 1])
        #expect(map.trails(by: WorldPoint(at(-100, 0)), within: 50 / across).isEmpty)
        #expect(MapTrails().trails(by: WorldPoint(at(0, 0)), within: 1).isEmpty)
    }

    @Test func aTrailInSightHasAPlaceHalfwayAlongIt() throws {
        let line = (0...100).map { at(Double($0) * 10, 0) }
        let map = Self.map([Self.hike("a", [line]), Self.hike("b", [[at(0, 5000), at(10, 5000)]])])
        let seen = map.trails(from: WorldPoint(at(-10, 100)), to: WorldPoint(at(405, -100)))
        #expect(seen.keys.sorted() == [0])
        let place = try #require(seen[0]?.place.coordinate)
        // Of the 400 m in sight.
        #expect(abs(place.distance(to: at(200, 0))) < 130)
        #expect(abs(place.latitude - at(0, 0).latitude) < 0.0001)
    }

    // MARK: Of an edition

    private final class Counter: Sendable { let names = Mutex<[String]>([]) }

    private func edition(
        _ change: (inout MadeUpEdition) -> Void
    ) async throws -> (edition: Edition, read: @Sendable () -> [String]) {
        let folder = try temporaryFolder()
        try MadeUpEdition.make(change).write(to: folder)
        var store = LibraryStore(
            root: try temporaryFolder().appending(path: "Trails"), bundle: folder, keys: [MadeUpEdition.key],
            isOnWatch: true)
        let read = Counter()
        store.disk.willRead = { name in read.names.withLock { $0.append(name) } }
        let edition = try await Library(store: store, quick: Nowhere(), slow: Nowhere()).open(isHiking: false)
        return (edition, { read.names.withLock { names in names.filter { $0.hasPrefix("trails-") } } })
    }

    /// From where nobody can tell the parts of a trail it is red as a whole, however short the part is that is closed: a part
    /// that is left out as too short would leave the rest looking like any other trail.
    @Test func aShortClosedPartIsSeenFromFarAway() async throws {
        let long = (0...100).map { at(Double($0) * 200, 0) }
        // Another trail runs 15 m beside it for 800 m, and is closed. Its own record says nothing, so it is no closure of b.
        let beside = (0...100).map { at(Double($0) * 200 + 1000, 12_000) }
        let (edition, _) = try await edition {
            $0.hikes = ["east": ["a", "b", "d", "e", "f"], "west": ["c"]]
            $0.lines = [
                "a": long, "b": beside, "c": [at(0, 90_000), at(9000, 90_000)],
                // Too small for the map from the farthest away.
                "d": [at(4000, 12_015), at(4800, 12_015)],
                // Shares some of a, where that is open.
                "e": Array(long[60...80]) + [at(16_000, 7000)],
                // Only crosses d.
                "f": [at(4400, 9000), at(4400, 19_000)],
            ]
            $0.closed = ["d"]
            // 100 m of 20 km.
            $0.closedParts = ["a": [[at(5000, 0), at(5100, 0)]]]
        }
        let place = Dictionary(uniqueKeysWithValues: edition.hikes.enumerated().map { ($1.id, $0) })
        let outlines = await TrailsOnMap(edition).outlines()
        for (name, map) in [("far", outlines.far), ("middle", outlines.middle)] {
            func looks(_ id: String) -> Set<MapTrails.Look> {
                Set(
                    map.lines.filter { line in
                        line.pieces.contains { map.trails(of: map.pieces[Int($0)]).contains(Int32(place[id] ?? -1)) }
                    }.map(\.look))
            }
            #expect(looks("a") == [.somewhereClosed], "\(name)")
            #expect(looks("b") == [.noneListed], "\(name)")
            #expect(
                looks("c") == [.noneListed] && looks("e") == [.noneListed] && looks("f") == [.noneListed], "\(name)")
            #expect(looks("d") == (name == "far" ? [] : [.closed]))
            // Where e shares the path of a, that is red too, and all of it is there.
            let red = map.lines.filter { $0.look == .somewhereClosed }.map { Self.length(map, $0) }.max() ?? 0
            #expect(abs(red - 20_000) < 200, "\(name)")
        }
        // From where the parts can be told only that part is.
        let near = outlines.near.lines.filter { $0.look == .closed }.map { Self.length(outlines.near, $0) }.sorted()
        #expect(near.count == 2 && abs((near.first ?? 0) - 100) < 2)
        #expect(!outlines.near.lines.contains { $0.look == .somewhereClosed })
    }

    /// The data has a closure in the record of every trail that shares the path. One that only runs beside a closed trail stays
    /// as it is, however large the closed one is, and whether all of it is closed or a part.
    @Test func aTrailBesideAClosedOneStaysAsItIs() async throws {
        for isPart in [false, true] {
            let (edition, _) = try await edition {
                $0.lines = [
                    "a": [at(0, 0), at(3000, 0), at(6000, 4000)],
                    "b": [at(0, -6000), at(2000, 15), at(2600, 15), at(6000, -4000)],
                    "c": [at(0, 90_000), at(9000, 90_000)],
                ]
                if isPart { $0.closedParts = ["a": [[at(2100, 0), at(2500, 0)]]] } else { $0.closed = ["a"] }
            }
            let outlines = await TrailsOnMap(edition).outlines()
            for map in [outlines.far, outlines.middle] {
                let own = map.lines.filter { line in
                    line.pieces.contains {
                        map.trails(of: map.pieces[Int($0)]).contains { edition.hikes[Int($0)].id == "b" }
                    }
                }
                #expect(!own.isEmpty && own.allSatisfy { $0.look == .noneListed })
                // Where it leaves the other one it is there on both sides.
                #expect(own.reduce(0) { $0 + Self.length(map, $1) } > 10_000)
                #expect(map.lines.contains { $0.look == (isPart ? .somewhereClosed : .closed) })
            }
        }
    }

    /// A newer edition can come while the outlines of the old one are worked out. Both at once would be too much for a watch.
    @Test func theNextOutlinesWaitForTheEndOfTheLast() async throws {
        let (edition, _) = try await edition { _ in }
        let log = Counter()
        let old = TrailsOnMap(edition, after: nil) { edition, places, boxes in
            log.names.withLock { $0.append("old begins") }
            // As long as it isn't cancelled, but not for ever.
            for _ in 0..<2000 where !Task.isCancelled { usleep(5000) }
            let made = TrailsOnMap.make(edition, places, boxes)
            log.names.withLock { $0.append(made == nil ? "old ends early" : "old ends") }
            return made
        }
        let asked = Task { await old.outlines() }
        while log.names.withLock(\.isEmpty) { try await Task.sleep(for: .milliseconds(5)) }
        // One in between that nobody ever asks for its outlines doesn't let the next one begin sooner.
        let between = TrailsOnMap(edition, after: Task { await old.stop() })
        let new = TrailsOnMap(edition, after: Task { await between.stop() }) { edition, places, boxes in
            log.names.withLock { $0.append("new begins") }
            return TrailsOnMap.make(edition, places, boxes)
        }
        #expect(await !new.outlines().near.lines.isEmpty)
        #expect(log.names.withLock { $0 } == ["old begins", "old ends early", "new begins"])
        // Whoever still waits for the old ones gets none, and nobody begins them again.
        #expect(await asked.value.near.lines.isEmpty)
        #expect(await old.outlines().near.lines.isEmpty)
        #expect(await between.outlines().near.lines.isEmpty)
        #expect(await old.ready == nil)
        #expect(log.names.withLock(\.count) == 3)
    }

    /// Those of the old edition would else stay in memory while the new ones are worked out.
    @Test func nothingIsLeftOfOutlinesThatWereStopped() async throws {
        let (edition, _) = try await edition { _ in }
        let done = TrailsOnMap(edition)
        #expect(await !done.outlines().near.lines.isEmpty)
        let square = MapTileID(zoom: TrailsOnMap.level, at: WorldPoint(try #require(edition.hikes[0].lines[0].first)))
        #expect(await done.exact([square]).count == 1)
        #expect(await done.bytes > 0)
        await done.stop()
        #expect(await done.ready == nil)
        #expect(await done.bytes == 0)
        _ = await done.exact([square])
        #expect(await done.bytes == 0)

        // They can be ready at the very moment it is stopped, too late to be given up.
        let log = Counter()
        let late = TrailsOnMap(edition, after: nil) { edition, places, boxes in
            let made = TrailsOnMap.make(edition, places, boxes)
            log.names.withLock { $0.append("made") }
            for _ in 0..<2000 where !Task.isCancelled { usleep(5000) }
            return made
        }
        let asked = Task { await late.outlines() }
        while log.names.withLock(\.isEmpty) { try await Task.sleep(for: .milliseconds(5)) }
        await late.stop()
        #expect(await asked.value.near.lines.isEmpty)
        #expect(await late.ready == nil)
    }

    /// Outlines have a shared path once, with the first trail on it. A tap has to find the others too.
    @Test func aTapFindsAllTrailsOfAPathByTheirOutlines() async throws {
        let shared = (0...20).map { at(Double($0) * 100, 0) }
        let (edition, read) = try await edition {
            $0.lines = [
                "a": shared, "b": (0...20).map { at(Double($0) * 100, 15) } + [at(2000, 3000)],
                "c": [at(0, 500), at(2000, 500)],
            ]
        }
        let trails = TrailsOnMap(edition)
        let across = MapTrails.earth * cos(at(0, 0).latitude * .pi / 180)
        let place = WorldPoint(at(1000, -40))
        let near = await trails.outlines().near
        #expect(near.trails(by: place, within: 100 / across).count == 1)
        let found = await trails.byOutline(at: place, within: 100 / across)
        #expect(found.map { edition.hikes[$0.trail].id } == ["a", "b"])
        #expect(found.map { ($0.distance * across).rounded() } == [40, 55])
        #expect(await trails.byOutline(at: WorldPoint(at(1000, -900)), within: 100 / across).isEmpty)
        #expect(read().isEmpty)
    }

    @Test func fromFarAwayTheOutlinesAreEnough() async throws {
        let (edition, read) = try await edition { _ in }
        let outlines = await TrailsOnMap(edition).outlines()
        #expect(outlines.near.lines.count > 0)
        #expect(outlines.near.pieces.reduce(into: Set()) { $0.formUnion(outlines.near.trails(of: $1)) } == [0, 1, 2])
        #expect(outlines.far.points.count <= outlines.near.points.count)
        #expect(read().isEmpty)
    }

    @Test func fromCloseUpItReadsTheExactLinesOfASquareOnce() async throws {
        let exact = (0...10).map { at(Double($0) * 30, $0.isMultiple(of: 2) ? 9 : -9) }
        let (edition, read) = try await edition {
            // The outline is 9 m beside it, as in the catalog.
            $0.lines = ["a": exact, "b": [at(20_000, 0), at(20_500, 0)], "c": [at(200_000, 0), at(201_000, 0)]]
            $0.outlines = ["a": [exact[0], exact[10]]]
        }
        let trails = TrailsOnMap(edition)
        let square = MapTileID(zoom: TrailsOnMap.level, at: WorldPoint(exact[5]))
        let next = MapTileID(zoom: TrailsOnMap.level, at: WorldPoint(at(20_200, 0)))
        #expect(await trails.known([square]).isEmpty)
        let found = await trails.exact([square, next])
        #expect(found.count == 2)
        #expect(found[square]?.points == exact.map { MapTrails.point(WorldPoint($0)) })
        #expect(found[next]?.pieces.map { Array(found[next]!.trails(of: $0)) } == [[1]])
        // Both are in the same region, and that is read once.
        #expect(read().count == 1)
        #expect(await trails.exact([square]).count == 1)
        #expect(await trails.known([square, next]).count == 2)
        #expect(read().count == 1)
        // A square without a trail is as good as one with some, and nothing has to be read for it.
        let empty = MapTileID(zoom: TrailsOnMap.level, at: WorldPoint(at(90_000, 90_000)))
        #expect(await trails.exact([empty])[empty]?.lines.isEmpty == true)
        #expect(read().count == 1)
    }

    @Test func onlyAFewSquaresStayInMemory() async throws {
        let (edition, _) = try await edition { _ in }
        let trails = TrailsOnMap(edition)
        let squares = (Int32(0)..<20).compactMap { MapTileID(zoom: TrailsOnMap.level, x: 500 + $0, y: 700) }
        for square in squares { _ = await trails.exact([square]) }
        #expect(await trails.known(squares).keys.sorted { $0.x < $1.x } == squares.suffix(6))
        await trails.forget()
        #expect(await trails.known(squares).isEmpty)
    }

    /// Its trails are read for another square when it is stopped. Whoever waits gets nothing, not even what was there before.
    @Test func nothingComesFromSquaresThatWereStopped() async throws {
        let (edition, _) = try await edition { $0.lines = ["c": [at(0, 90_000), at(300, 90_000)]] }
        let log = Counter()
        let (reached, goOn) = (DispatchSemaphore(value: 0), DispatchSemaphore(value: 0))
        var store = edition.store
        store.disk.willRead = { name in
            guard name.hasPrefix("trails-"),
                log.names.withLock({
                    $0.append(name); return $0.count == 2
                })
            else { return }
            reached.signal()
            // With all tests at once it can take a minute until the stop below has its turn.
            _ = goOn.wait(timeout: .now() + 300)
        }
        let trails = TrailsOnMap(try Edition(edition.index, in: store))
        let squares = try ["a", "c"].map { id in
            let hike = try #require(edition.hikes.first { $0.id == id })
            return MapTileID(zoom: TrailsOnMap.level, at: WorldPoint(try #require(hike.lines[0].first)))
        }
        #expect(await trails.exact([squares[0]]).count == 1)
        let asked = Task { await trails.exact(squares) }
        await withCheckedContinuation { done in
            DispatchQueue.global().async {
                _ = reached.wait(timeout: .now() + 300)
                done.resume()
            }
        }
        await trails.stop()
        goOn.signal()
        #expect(await asked.value.isEmpty)
        #expect(await trails.bytes == 0)
        #expect(log.names.withLock(\.count) == 2)
    }

    // MARK: Closures around a hike

    /// About as on the smallest watch, m.
    private static let reach = ClosuresAround.Reach(near: 600, fromAfar: 20_000)

    private func looks(_ map: MapTrails?) -> [MapTrails.Look] {
        Set(map?.lines.map(\.look) ?? []).sorted { "\($0)" < "\($1)" }
    }

    private func around(_ hike: Hike, from number: Int?, in edition: Edition) async throws -> ClosuresAround {
        try await edition.exactly(edition.answer(edition.closures(around: hike, from: number, reach: Self.reach)))
    }

    /// Its own trail is closed, and one that crosses it, and one far away.
    private func closedAround() async throws -> (edition: Edition, hike: Hike) {
        let edition = try await edition {
            $0.number = 5
            $0.hikes = ["east": ["a", "b", "d"], "west": ["c"]]
            $0.lines = [
                "a": [at(0, 0), at(3000, 0)], "b": [at(1500, -500), at(1500, 500)], "d": [at(0, 300), at(3000, 300)],
                "c": [at(0, 90_000), at(9000, 90_000)],
            ]
            $0.closed = ["a", "b", "c"]
        }.edition
        // As it was in an older one, where nothing was closed.
        var hike = try #require(edition.hikes.first { $0.id == "a" })
        (hike.access.status, hike.sections) = (.noClosureListed, [])
        return (edition, hike)
    }

    /// What is closed here can be open again there. What is closed on others counts anyway.
    @Test func onlyAHikeFromNewerTrailsKnowsItsOwnBetter() async throws {
        let (edition, hike) = try await closedAround()
        for number in [4, 5, nil] {
            #expect(try await self.around(hike, from: number, in: edition).trails == ["a", "b"])
        }
        let around = try await around(hike, from: 6, in: edition)
        #expect(around.trails == ["b"] && looks(around.exact) == [.closed])
        // One without a trail has none of its own.
        var free = Hike.withoutTrail(named: "")
        free.lines = hike.lines
        #expect(try await self.around(free, from: 6, in: edition).trails == ["a", "b"])
    }

    /// Two hikes on the same path from different trails are two questions, so the answer to one is never taken for the other.
    @Test func theQuestionHasAllThatTheAnswerDependsOn() async throws {
        let (edition, hike) = try await closedAround()
        let question = edition.closures(around: hike, from: 4, reach: Self.reach)
        #expect(question != edition.closures(around: hike, from: 6, reach: Self.reach))
        #expect(question == edition.closures(around: hike, from: nil, reach: Self.reach))
        var other = hike
        other.lines = [[at(0, 0), at(3000, 40)]]
        #expect(question != edition.closures(around: other, from: 4, reach: Self.reach))
        #expect(question != edition.closures(around: hike, from: 4, reach: .init(near: 600, fromAfar: 600)))
        #expect(edition.answer(question).question == question)
    }

    /// From farther out the line of the hike covers more of the map. What is only under it then is red too, but it isn't read,
    /// and nobody speaks of it.
    @Test func theLineOfTheHikeCoversMoreFromFartherOut() async throws {
        let (edition, read) = try await edition {
            $0.hikes = ["east": ["a", "b", "d", "e", "f"], "west": ["c"]]
            $0.lines = [
                "a": [at(0, 0), at(9000, 0)], "b": [at(0, 150), at(9000, 150)], "d": [at(0, 5000), at(9000, 5000)],
                "e": [at(0, 30_000), at(9000, 30_000)], "f": [at(0, -300), at(9000, -300)],
                "c": [at(0, 90_000), at(9000, 90_000)],
            ]
            $0.closed = ["b", "d", "e"]
        }
        let around = try await around(try #require(edition.hikes.first { $0.id == "a" }), from: nil, in: edition)
        func trails(_ map: MapTrails?) -> Set<Hike.ID> {
            Set(map?.pieces.flatMap { map?.trails(of: $0) ?? [] }.map { edition.hikes[Int($0)].id } ?? [])
        }
        #expect(trails(around.near) == ["b"] && trails(around.fromAfar) == ["b", "d"])
        #expect(!around.isSomethingClose && around.exact?.lines.isEmpty == true && read().isEmpty)
    }

    /// Nobody knows which part it is, so all of the trail is as on the map without the hike.
    @Test func aClosureWithoutAPlaceIsAround() async throws {
        let edition = try await edition {
            $0.lines = ["a": [at(0, 0), at(3000, 0)]]
            $0.closedParts = ["a": []]
        }.edition
        let hike = try #require(edition.hikes.first { $0.id == "a" })
        #expect(hike.hasUnplacedClosure)
        let around = try await around(hike, from: nil, in: edition)
        for map in [around.fromAfar, around.near, around.exact] { #expect(looks(map) == [.somewhereClosed]) }
    }

    /// From close up only the closed part is drawn, from far away all of the trail, as on the map.
    @Test func aClosedPartIsAroundAsTheMapHasIt() async throws {
        let edition = try await edition {
            $0.lines = ["a": [at(0, 0), at(3000, 0)]]
            $0.closedParts = ["a": [[at(1000, 0), at(1400, 0)]]]
        }.edition
        let around = try await around(try #require(edition.hikes.first { $0.id == "a" }), from: nil, in: edition)
        func length(_ map: MapTrails?) -> Double {
            map.map { map in map.lines.reduce(0) { $0 + Self.length(map, $1) } } ?? 0
        }
        #expect(looks(around.near) == [.closed] && abs(length(around.near) - 400) < 15)
        #expect(looks(around.exact) == [.closed] && abs(length(around.exact) - 400) < 15)
        #expect(looks(around.fromAfar) == [.somewhereClosed] && length(around.fromAfar) > 2800)
    }

    /// What is in memory is there anyway, and that the rest couldn't be read is said, so that it is asked for again.
    @Test func closuresThatCantBeReadAreThereByTheirOutlines() async throws {
        let (edition, hike) = try await closedAround()
        for region in edition.index.regions {
            try FileManager.default.removeItem(at: #require(edition.store.url(of: region.trails)))
        }
        let around = edition.answer(edition.closures(around: hike, from: nil, reach: Self.reach))
        #expect(looks(around.near) == [.closed] && around.exact == nil)
        await #expect(throws: (any Error).self) { _ = try await edition.exactly(around) }
    }

    @Test func nothingIsReadWhereNothingIsClosed() async throws {
        let (edition, read) = try await edition { $0.closed = ["c"] }
        let around = try await around(try #require(edition.hikes.first { $0.id == "a" }), from: nil, in: edition)
        #expect(!around.isSomethingClose && around.near.lines.isEmpty && around.exact?.lines.isEmpty == true)
        #expect(read().isEmpty)
    }

    /// The outlines are up to 10 m beside the trail, and better than nothing.
    @Test func whatCantBeReadIsLeftOut() async throws {
        let (edition, _) = try await edition { $0.lines = ["a": [at(0, 0), at(300, 0)]] }
        try FileManager.default.removeItem(at: #require(edition.store.url(of: edition.index.regions[0].trails)))
        let trails = TrailsOnMap(edition)
        #expect(await trails.exact([MapTileID(zoom: TrailsOnMap.level, at: WorldPoint(at(100, 0)))]).isEmpty)
        #expect(await trails.outlines().near.lines.count > 0)
    }
}
