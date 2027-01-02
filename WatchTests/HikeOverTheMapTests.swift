import SwiftUI
import Testing

@testable import TrailGoodWatch
@testable import TrailKit

/// A hike lies over the full map, and its line covers what the map has in red there. So that is drawn once more over the hike,
/// whatever the hike itself says: it can be from the iPhone, with other trails than those of the watch.
@MainActor
final class HikeOverTheMapTests {
    private static let trail = "norway-ridge-pathway"
    private let root = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    private var made: [TestEdition] = []

    isolated deinit {
        for published in made { published.remove() }
        try? FileManager.default.removeItem(at: root)
    }

    /// The trails as they were when the hike began, and those of the watch since then.
    private func editions(
        closed: Set<String> = [], somewhere: Set<String> = []
    ) async throws -> (old: Edition, new: Edition, published: TestEdition) {
        let published = try TestEdition(daysOldInApp: 10, closedSince: closed, closedSomewhereSince: somewhere)
        made.append(published)
        let key = try #require(SigningKey(id: "test", base64: published.publicKey))
        func edition(_ folder: URL) async throws -> Edition {
            try await Library.onWatch(root: root.appending(path: UUID().uuidString), bundle: folder, key: key)
                .open(isHiking: false)
        }
        let (old, new) = (try await edition(published.inApp), try await edition(published.folder))
        #expect(new.number > old.number)
        return (old, new, published)
    }

    /// Along the longest line of the trail, with every place of it or only some.
    private func route(in edition: Edition, every step: Int = 1) async throws -> Hike {
        let hike = try #require(try await edition.hike(Self.trail))
        let line = try #require(hike.lines.max { $0.count < $1.count })
        let plan = await edition.plan(Route(name: "Mine", savedAt: 0, line: line))
        try #require(plan.isReady && plan.hike.id == Self.trail)
        var route = plan.hike
        func some(_ line: [Coordinate]) -> [Coordinate] {
            line.indices.filter { $0.isMultiple(of: step) || $0 == line.count - 1 }.map { line[$0] }
        }
        let fewer = some(route.route?.line ?? [])
        route.route?.line = fewer
        // As a route that is saved, it is one line with only those places.
        if step > 1 { route.lines = [fewer] }
        return route
    }

    /// As it comes from the iPhone.
    private func handed(_ hike: Hike, from number: Int?) throws -> HandedHike {
        try HikePaper(.hike, HandedHike(hike, HikeRecording(hike: hike, startedAt: 0, edition: number))).value()
    }

    /// The hike over the map, at once or when all is read.
    private func opened(
        _ hike: Hike, from number: Int?, at zoom: Double, isRead: Bool = true, _ keeper: MapTrailsKeeper,
        in edition: Edition
    ) async throws -> Seen {
        let line = try #require(hike.route?.line ?? hike.lines.max { $0.count < $1.count })
        let camera = MapCamera(middle: WorldPoint(line[line.count / 2]), zoom: zoom)
        let hiking = FullMap.Hiking(map: HikeMap(ground: MapGround(hike), ahead: [line]), edition: number, start: nil)
        let question = edition.closures(around: hike, from: number, reach: MapSketch.reach)
        if isRead { #expect(await keeper.exactClosures(question, in: edition) != nil) }
        return Seen(
            sketch: MapScreen.sketch(hiking, keeper.closures(question, in: edition), edition: edition.number),
            camera: camera)
    }

    /// What lies over the map, and where on it the screen is.
    private struct Seen {
        var sketch: MapSketch
        var camera: MapCamera
    }

    private func colors(_ map: Seen) throws -> (red: Int, green: Int, anyGreen: Int, amber: Int) {
        let picture = MapPainter(scale: 1).picture(
            of: map.sketch, at: map.camera, CGSize(width: 200, height: 240), margin: 0)
        let dots = try pixels(#require(picture))
        return (
            dots.count { $0.red > 150 && $0.green < 170 && $0.blue < 170 },
            dots.count { $0.green > 150 && $0.red < 150 && $0.green > $0.blue },
            // Also the thinnest line, as nothing else over the map is greener than red.
            dots.count { Int($0.green) > Int($0.red) + 25 },
            dots.count { $0.red > 170 && $0.green > 120 && $0.blue < 100 }
        )
    }

    /// From where parts can't be told, from where the outlines are enough, and from close up.
    private static let zooms = [9.0, 11, 12.5, 13.75, 16]

    private func isRed(
        _ hike: Hike, from number: Int?, _ keeper: MapTrailsKeeper, in edition: Edition,
        at line: SourceLocation = #_sourceLocation
    ) async throws {
        for isRead in [false, true] {
            for zoom in Self.zooms {
                let seen = try colors(await opened(hike, from: number, at: zoom, isRead: isRead, keeper, in: edition))
                #expect(seen.red > 10, "Zoom \(zoom), read: \(isRead)", sourceLocation: line)
            }
        }
    }

    private let keeper = MapTrailsKeeper(MapsOnWatch { [] })

    @Test func aClosureThatOnlyTheWatchKnowsIsOnATrailFromTheIPhone() async throws {
        let (old, new, _) = try await editions(closed: [Self.trail])
        let began = try handed(try #require(try await old.hike(Self.trail, withHeights: true)), from: old.number)
        try await isRed(began.hike, from: began.recording.edition, keeper, in: new)
        try await isRed(began.hike, from: nil, keeper, in: new)
        // On newer trails than those of the watch it can be open again, and that is what the hike says.
        let newer = try colors(await opened(began.hike, from: new.number + 1, at: 13.75, keeper, in: new))
        #expect(newer.red == 0 && newer.green > 50)
    }

    /// The same route from newer trails, where it is open again, and then from older ones. What is known of the first says
    /// nothing of the second.
    @Test func aRouteFromOlderTrailsIsntTakenForTheSameFromNewerOnes() async throws {
        let (old, new, _) = try await editions(closed: [Self.trail])
        let hike = try handed(try await route(in: old), from: old.number).hike
        #expect(try colors(await opened(hike, from: new.number + 1, at: 13.75, keeper, in: new)).red == 0)
        try await isRed(hike, from: old.number, keeper, in: new)
        #expect(try colors(await opened(hike, from: new.number + 1, at: 13.75, keeper, in: new)).red == 0)
    }

    /// Where nobody can say which part is closed the map has green with red. A green line over it would be more than anybody
    /// knows.
    @Test func aClosureWithoutAPlaceIsOnARouteFromTheIPhone() async throws {
        let (old, new, _) = try await editions(somewhere: [Self.trail])
        #expect(try #require(new.outline(Self.trail)).hasUnplacedClosure)
        let hike = try await route(in: old)
        for number in [old.number, new.number, nil] { try await isRed(hike, from: number, keeper, in: new) }
    }

    /// The trail can have got a place in the middle of what was one step.
    @Test func aClosedTrailWithOtherPointsIsOnARouteFromTheIPhone() async throws {
        let (old, new, _) = try await editions(closed: [Self.trail])
        let hike = try await route(in: old, every: 2)
        #expect(hike.route?.line.count ?? 0 > 10)
        try await isRed(hike, from: old.number, keeper, in: new)
    }

    /// A closed way has nothing at its sides that looks like one to follow, also where its outline lies beside it.
    @Test(arguments: [10.0, 11, 13, 13.45, 14, 15]) func nothingGreenIsBesideAClosedWay(zoom: Double) async throws {
        let (old, new, _) = try await editions(closed: [Self.trail])
        let trail = try #require(try await old.hike(Self.trail, withHeights: true))
        for hike in [trail, try await route(in: old)] {
            let hike = try handed(hike, from: old.number).hike
            for isRead in [false, true] {
                let keeper = MapTrailsKeeper(MapsOnWatch { [] })
                let seen = try colors(
                    await opened(hike, from: old.number, at: zoom, isRead: isRead, keeper, in: new))
                #expect(seen.red > 10 && seen.anyGreen == 0, "Read: \(isRead), \(seen)")
            }
        }
    }

    /// Its points as the iPhone has them can be some meters from those of the watch.
    @Test(arguments: [11.0, 13, 14, 15, 16, 17]) func nothingGreenIsBesideAClosedWayThatWasMoved(zoom: Double)
        async throws
    {
        let (old, new, _) = try await editions(closed: [Self.trail])
        let line = try #require(try await old.hike(Self.trail)?.lines.max { $0.count < $1.count })
        var hike = try #require(try await old.hike(Self.trail))
        hike.lines = [beside(line, by: 7)]
        let seen = try colors(await opened(hike, from: old.number, at: zoom, keeper, in: new))
        #expect(seen.red > 10 && seen.anyGreen == 0, "\(seen)")
    }

    /// The same way so many meters to its left.
    private func beside(_ line: [Coordinate], by metres: Double) -> [Coordinate] {
        zip(line, line.dropFirst()).compactMap { from, to in
            let narrow = cos(from.latitude * .pi / 180)
            let (north, east) = (to.latitude - from.latitude, (to.longitude - from.longitude) * narrow)
            let step = hypot(north, east) * 111_195 / metres
            guard step > 0 else { return nil }
            return Coordinate(
                latitude: from.latitude + east / step, longitude: from.longitude - north / step / narrow)
        }
    }

    /// Whoever turns back on a way that was closed meanwhile is led along it, so both are to be seen.
    @Test(arguments: [9.0, 11, 13, 14, 15]) func theWayBackStaysInSightOnAClosedWay(zoom: Double) async throws {
        let (old, new, _) = try await editions(closed: [Self.trail])
        let hike = try await route(in: old)
        var map = try await opened(hike, from: old.number, at: zoom, keeper, in: new)
        map.sketch.back = try #require(map.sketch.ahead?.first)
        let seen = try colors(map)
        #expect(seen.red > 10 && seen.amber > 10, "\(seen)")
    }

    /// An open way 40 m beside a closed one. From where the two can be told it is still there to follow.
    @Test(arguments: [12.0, 13, 14, 15]) func anOpenWayBesideAClosedOneStaysGreen(zoom: Double) async throws {
        let long = "north-eastern-state-trail"
        let (_, edition, _) = try await editions(closed: [long])
        let line = try #require(try await edition.hike(long)?.lines.max { $0.count < $1.count })
        var hike = Hike.withoutTrail(named: "Beside it")
        (hike.id, hike.region, hike.lines) = ("beside", nil, [beside(line, by: 40)])
        let question = edition.closures(around: hike, from: nil, reach: MapSketch.reach)
        let camera = MapCamera(middle: WorldPoint(line[line.count / 2]), zoom: zoom)
        var map = Seen(
            sketch: MapSketch(edition: edition.number, ground: MapGround(hike), ahead: hike.lines), camera: camera)
        for closures in [edition.answer(question), try #require(await keeper.exactClosures(question, in: edition))] {
            map.sketch.closures = closures
            let seen = try colors(map)
            #expect(seen.red > 50 && seen.anyGreen > 100, "\(seen)")
        }
    }

    /// Only a part of it is closed, and the rest is still the way to follow.
    @Test func theOpenRestOfAWayStaysGreen() async throws {
        let (_, edition, _) = try await editions()
        let hike = try #require(try await edition.hike("high-country-pathway"))
        let part = try #require(hike.lines(.closed).first)
        for zoom in [11.0, 13, 14, 15] {
            var map = try await opened(hike, from: nil, at: zoom, keeper, in: edition)
            map.camera = MapCamera(middle: WorldPoint(part[0]), zoom: zoom)
            map.sketch.ahead = hike.lines
            let seen = try colors(map)
            #expect(seen.red > 10 && seen.green > 50, "Zoom \(zoom): \(seen)")
        }
    }

    /// From far out the line of the hike lies over trails beside it too. What is closed there stays red.
    @Test func theLineOfTheHikeCoversNoClosureBesideIt() async throws {
        let long = "north-eastern-state-trail"
        let (_, edition, _) = try await editions(closed: [long])
        let lines = try #require(try await edition.hike(long)).lines
        let box = (
            south: try #require(lines.joined().map(\.latitude).min()),
            north: try #require(lines.joined().map(\.latitude).max()),
            east: try #require(lines.joined().map(\.longitude).max())
        )
        let farthest = MapCamera.farthest(CGSize(width: 162, height: 197))
        for (away, zoom, isClose) in [(50.0, 9.0, true), (150, 9, false), (500, 10, false), (5000, farthest, false)] {
            let east = box.east + away / (111_195 * cos(box.north * .pi / 180))
            var hike = Hike.withoutTrail(named: "Beside it")
            (hike.id, hike.region) = ("beside", nil)
            hike.lines = [
                [Coordinate(latitude: box.south, longitude: east), Coordinate(latitude: box.north, longitude: east)]
            ]
            let closures = edition.answer(edition.closures(around: hike, from: nil, reach: MapSketch.reach))
            let last = try #require(lines.joined().max { $0.longitude < $1.longitude })
            let camera = MapCamera(middle: WorldPoint(last), zoom: zoom)
            var map = Seen(
                sketch: MapSketch(edition: edition.number, ground: MapGround(hike), ahead: hike.lines), camera: camera)
            #expect(try colors(map).red == 0)
            map.sketch.closures = closures
            #expect(try colors(map).red > 5, "\(away) m")
            #expect(closures.isSomethingClose == isClose, "\(away) m")
        }
    }

    /// The way ahead is what a hiker opens the map for, so it waits for nothing, and neither does the red over it. Only its
    /// exact lines are read, once for a hike.
    @Test func theHikeIsThereAtOnce() async throws {
        let shared = try #require(try await Library.inTheApp().open(isHiking: false).sharedPlaces().first)
        let (_, edition, published) = try await editions(closed: [shared.trails[1]])
        let hike = try #require(try await edition.hike(shared.trails[0]))
        let camera = MapCamera(middle: WorldPoint(shared.place), zoom: 14)
        let hiking = FullMap.Hiking(
            map: HikeMap(ground: MapGround(hike), ahead: hike.lines), edition: edition.number)
        let question = edition.closures(around: hike, from: edition.number, reach: MapSketch.reach)
        func seen(_ hiking: FullMap.Hiking, _ closures: ClosuresAround?) -> Seen {
            Seen(sketch: MapScreen.sketch(hiking, closures, edition: edition.number), camera: camera)
        }
        func see(_ keeper: MapTrailsKeeper) throws -> (red: Int, green: Int, anyGreen: Int, amber: Int) {
            try colors(seen(hiking, keeper.closures(question, in: edition)))
        }
        let alone = try colors(seen(hiking, nil))
        #expect(alone.red == 0 && alone.green > 50)
        // The dots of land that may be private are on it from the start too.
        var doubted = hike
        doubted.mayBePrivate = "no_public_owner_found"
        let dotted = FullMap.Hiking(
            map: HikeMap(ground: MapGround(doubted), ahead: hike.lines), edition: edition.number)
        #expect(try colors(seen(dotted, nil)).green < alone.green)
        #expect(keeper.closures(question, in: edition).exact == nil)
        #expect(try see(keeper).red > 10)
        #expect(await keeper.exactClosures(question, in: edition) != nil)
        #expect(keeper.closures(question, in: edition).exact != nil)
        #expect(try see(keeper).red > 10)

        for folder in [published.folder, root] {
            for path in try FileManager.default.subpathsOfDirectory(atPath: folder.path)
            where path.split(separator: "/").last?.hasPrefix("trails-") == true {
                try FileManager.default.removeItem(at: folder.appending(path: path))
            }
        }
        #expect(await keeper.exactClosures(question, in: edition) != nil)
        // Where nothing can be read the outlines still say it.
        let other = MapTrailsKeeper(MapsOnWatch { [] })
        #expect(await other.exactClosures(question, in: edition) == nil)
        #expect(try see(other).red > 10)
    }

    @Test func whatVoiceOverSaysIsNeverMoreThanIsKnown() async throws {
        let (old, new, _) = try await editions(closed: [Self.trail])
        let trail = try #require(old.outline(Self.trail))
        let (closed, route) = (try #require(new.outline(Self.trail)), try await route(in: old))
        func words(_ hike: Hike, _ known: Hike? = nil, _ isSomethingClosed: Bool = false) -> String {
            MapWords.hike(hike, known: known, isSomethingClosed: isSomethingClosed)
        }
        let map = "Map of the trail and where you are"
        #expect(words(trail) == map && words(trail, trail) == map)
        #expect(words(trail, closed, true) == "The trail is closed. \(map)")
        var partly = trail
        partly.access.status = .partlyClosed
        #expect(words(trail, partly, true) == "A part of the trail is closed. \(map)")
        // How much of its trail is on a route nobody has looked at.
        #expect(words(route, closed, true) == "Something near this hike is closed. \(map)")
        #expect(words(.withoutTrail(named: ""), nil, true) == "Map of where you have walked and where you are")
    }

    /// To look at: a route from the iPhone over the map of the watch, on the smallest and on a large screen. The map of the
    /// watch is always dark. `TEST_RUNNER_MAPS_FROM=<folder>` has the land.
    @Test(
        .enabled(if: ProcessInfo.processInfo.environment["MAPS_FROM"] != nil),
        arguments: [("40mm", 162.0, 197.0), ("46mm", 208, 248)])
    func pictures(name: String, width: Double, height: Double) async throws {
        let size = CGSize(width: width, height: height)
        let whole = try await editions(closed: [Self.trail])
        let somewhere = try await editions(somewhere: [Self.trail])
        for (kind, old, new) in [("closed", whole.old, whole.new), ("somewhere", somewhere.old, somewhere.new)] {
            let hike = try await route(in: old)
            // Both have the same number, which two real editions never have.
            let keeper = MapTrailsKeeper(MapsOnWatch { [] })
            let studio = MapStudio(maps: .ofTheApp, trails: TrailsOnMap(new), scale: 2)
            for zoom in [9.0, 10.5, 12.5, 13.75, 15] {
                let map = try await opened(hike, from: old.number, at: zoom, keeper, in: new)
                let engine = MapEngine(studio, camera: map.camera, size: size, scale: 2)
                engine.hike.show(map.sketch)
                engine.isSeen = true
                func isReady() -> Bool {
                    !engine.pictures.isEmpty && engine.pictures.allSatisfy { !$0.isRough && $0.land != 0 }
                }
                for _ in 0..<100 where !isReady() { try await Task.sleep(for: .milliseconds(50)) }
                #expect(isReady(), "Zoom \(zoom)")
                let renderer = ImageRenderer(
                    content: ZStack {
                        MapPicturesView(engine: engine, size: size, scale: 2)
                        MapLayerView(engine: engine, layer: engine.hike, size: size, scale: 2)
                    }
                    .frame(width: width, height: height).clipped())
                renderer.scale = 2
                let image = try #require(renderer.uiImage?.pngData())
                Attachment.record(image, named: "route-\(kind)-\(zoom)-\(name).png")
            }
        }
    }
}
