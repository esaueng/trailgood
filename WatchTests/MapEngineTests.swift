import CoreGraphics
import Foundation
import SwiftUI
import Synchronization
import Testing

@testable import TrailGoodWatch
@testable import TrailKit

/// What a finger, the crown and the hiker do to the full map. The frames come from the tests, so nothing waits for a screen.
@MainActor
struct MapEngineTests {
    private static let size = MapDrawingTests.size
    private static let falls = MapDrawingTests.falls
    /// For all tests together: without optimization the outlines take some seconds.
    private static let trails = Task {
        let edition = try await Library.inTheApp().open(isHiking: false)
        return (edition: edition, trails: TrailsOnMap(edition))
    }

    private func engine(
        at zoom: Double = 13, _ place: WorldPoint = falls, isCalm: Bool = false, seen: Bool = false
    ) async throws -> MapEngine {
        let trails = try await Self.trails.value.trails
        let studio = MapStudio(maps: MapsOnWatch { [MapDrawingTests.file] }, trails: trails, scale: 2)
        let engine = MapEngine(studio, camera: MapCamera(middle: place, zoom: zoom), size: Self.size, scale: 2)
        engine.isSeen = seen
        engine.isCalm = isCalm
        return engine
    }

    /// Frames until nothing moves, 60 a second.
    /// - Returns: How long that takes, s.
    @discardableResult private func run(_ engine: MapEngine) -> Double {
        let start = ProcessInfo.processInfo.systemUptime
        var frames = 0.0
        while engine.isGliding, frames < 1200 {
            frames += 1
            engine.step(at: start + frames / 60)
        }
        return frames / 60
    }

    /// Points on the screen from the first place to the second.
    private func way(_ from: WorldPoint, _ to: WorldPoint, _ engine: MapEngine) -> CGSize {
        CGSize(width: (to.x - from.x) * engine.camera.world, height: (to.y - from.y) * engine.camera.world)
    }

    // MARK: The finger

    @Test func theMapStaysUnderTheFingerAndRunsOut() async throws {
        let engine = try await engine()
        let before = engine.camera.middle
        engine.drag(by: CGSize(width: 20, height: 0))
        engine.drag(by: CGSize(width: 50, height: -30))
        var moved = way(before, engine.camera.middle, engine)
        #expect(abs(moved.width + 50) < 0.6 && abs(moved.height - 30) < 0.6)
        #expect(!engine.isGliding)
        engine.endDrag(speed: CGSize(width: 400, height: 0))
        #expect(engine.isGliding)
        let time = run(engine)
        #expect((0.4...1.5).contains(time))
        moved = way(before, engine.camera.middle, engine)
        #expect((-170 ... -120).contains(moved.width) && abs(moved.height - 30) < 0.6)
    }

    @Test func aFingerHoldsAMapThatRuns() async throws {
        let engine = try await engine()
        engine.drag(by: CGSize(width: 5, height: 0))
        engine.endDrag(speed: CGSize(width: 800, height: 0))
        engine.step()
        engine.drag(by: .zero)
        let held = engine.camera.middle
        run(engine)
        #expect(!engine.isGliding && engine.camera.middle == held)
    }

    @Test func withReduceMotionNothingRunsOut() async throws {
        let engine = try await engine(isCalm: true)
        engine.drag(by: CGSize(width: 5, height: 0))
        engine.endDrag(speed: CGSize(width: 800, height: 0))
        #expect(!engine.isGliding)
        engine.turn(to: 15)
        #expect(!engine.isGliding && engine.camera.zoom == 15)
        engine.comeCloser(around: .zero)
        #expect(!engine.isGliding && engine.camera.zoom == 16)
    }

    @Test func aDoubleTapKeepsThePlaceUnderTheFinger() async throws {
        let engine = try await engine()
        let finger = CGPoint(x: 40, y: 190)
        let place = engine.camera.place(at: finger, in: Self.size)
        engine.comeCloser(around: finger)
        engine.step(at: ProcessInfo.processInfo.systemUptime + 0.2)
        #expect(engine.isGliding && (13.05...13.95).contains(engine.camera.zoom))
        for _ in 0..<2 {
            let point = engine.camera.point(place, in: Self.size)
            #expect(hypot(point.x - finger.x, point.y - finger.y) < 0.6)
            run(engine)
        }
        #expect(abs(engine.camera.zoom - 14) < 0.001)
    }

    // MARK: The crown

    @Test func theCrownKeepsTheMiddleAndEndsAtBothEnds() async throws {
        let engine = try await engine()
        engine.turn(to: 14.5)
        #expect(engine.zoom == 14.5)
        run(engine)
        #expect(abs(engine.camera.zoom - 14.5) < 0.001)
        let moved = way(Self.falls, engine.camera.middle, engine)
        #expect(hypot(moved.width, moved.height) < 1.5)
        engine.turn(to: 40)
        run(engine)
        #expect(engine.camera.zoom == engine.zooms.upperBound)
        engine.turn(to: -3)
        run(engine)
        #expect(engine.camera.zoom == engine.zooms.lowerBound)
        let all = way(MapCamera.wholeState(Self.size).middle, engine.camera.middle, engine)
        #expect(hypot(all.width, all.height) < 0.8)
        // Back to where it was, and not to the middle of the state.
        engine.turn(to: 13)
        run(engine)
        let back = way(Self.falls, engine.camera.middle, engine)
        #expect(hypot(back.width, back.height) < 1.5)
    }

    /// Pictures are made only for some zooms, so a map that rests has to be at one of them, or it would never be sharp.
    @Test func atRestEveryPixelIsOne() async throws {
        let engine = try await engine()
        engine.turn(to: 13.81)
        run(engine)
        try await wait { engine.camera.zoom == 13.875 || engine.camera.zoom == 13.75 }
        let world = engine.camera.world * 2
        let (x, y) = (engine.camera.middle.x * world, engine.camera.middle.y * world)
        #expect(abs(x - x.rounded()) < 0.001 && abs(y - y.rounded()) < 0.001)
    }

    // MARK: The hiker

    @Test func theMapGoesWithTheHikerUntilTheyMoveIt() async throws {
        let engine = try await engine()
        func onward(_ steps: Double) -> WorldPoint { WorldPoint(x: Self.falls.x + steps * 0.00001, y: Self.falls.y) }
        func isAt(_ place: WorldPoint) -> Bool {
            let way = way(place, engine.camera.middle, engine)
            return hypot(way.width, way.height) < 0.8
        }
        engine.hiker(at: onward(1))
        #expect(isAt(Self.falls) && !engine.isFollowing)
        engine.follow(zoom: 13.75)
        run(engine)
        #expect(isAt(onward(1)) && engine.isFollowing && abs(engine.camera.zoom - 13.75) < 0.07)
        engine.hiker(at: onward(2))
        #expect(isAt(onward(2)))
        // The crown doesn't end that, and both keep the hiker in the middle.
        engine.turn(to: 15)
        engine.step()
        engine.hiker(at: onward(3))
        run(engine)
        #expect(isAt(onward(3)) && engine.isFollowing)
        engine.drag(by: CGSize(width: 30, height: 0))
        engine.endDrag(speed: .zero)
        #expect(!engine.isFollowing)
        let there = engine.camera.middle
        engine.hiker(at: onward(9))
        #expect(engine.camera.middle == there)
        // From closer up than that it stays as close.
        engine.follow(zoom: 13.75)
        run(engine)
        #expect(isAt(onward(9)) && abs(engine.camera.zoom - 15) < 0.07)
    }

    /// A card at the bottom doesn't hide them, however close the map is.
    @Test func aboveACardTheHikerIsHigher() async throws {
        let engine = try await engine()
        engine.hiker(at: Self.falls)
        func isRaised(by points: Double) -> Bool {
            let place = engine.camera.point(Self.falls, in: Self.size)
            return abs(place.x - Self.size.width / 2) < 1 && abs(Self.size.height / 2 - points - place.y) < 2
        }
        engine.follow(zoom: 13.75, lift: 40)
        run(engine)
        #expect(isRaised(by: 40) && engine.isFollowing)
        for zoom in [15.5, 12] {
            engine.turn(to: zoom)
            for _ in 0..<4 { engine.step() }
            #expect(isRaised(by: 40))
            run(engine)
            #expect(isRaised(by: 40))
        }
        // The card grows while the map is still on its way.
        engine.follow(zoom: 14.5, lift: 0)
        engine.step()
        engine.keep(lift: 55)
        run(engine)
        #expect(isRaised(by: 55) && engine.isFollowing && engine.camera.zoom == 14.5)
        // And back in the middle without it.
        engine.keep(lift: 0)
        run(engine)
        #expect(isRaised(by: 0) && engine.isFollowing)
        // It doesn't take the hiker back who has moved the map.
        engine.follow(zoom: 13.75, lift: 40)
        run(engine)
        engine.drag(by: CGSize(width: 0, height: 30))
        engine.endDrag(speed: .zero)
        let there = engine.camera
        engine.keep(lift: 0)
        #expect(!engine.isGliding && engine.camera == there)
    }

    // MARK: Pictures

    @Test func theScreenIsCoveredWithSharpPicturesAndNoMore() async throws {
        let engine = try await engine(at: 14, onATrail().place, seen: true)
        // What there is of the map is drawn, then once more with the exact lines of the trails.
        try await wait { covers(engine) && engine.pictures.allSatisfy { !$0.isRough } }
        #expect(engine.pictures.count <= 9)
        try await wait { !engine.names.isEmpty && !engine.inSight.isEmpty }
        engine.turn(to: 16)
        run(engine)
        try await wait { covers(engine) && engine.pictures.allSatisfy { $0.id.zoom == 16 } }
        #expect(engine.pictures.count <= 9)
    }

    @Test func noNameCoversTheHiker() async throws {
        let place = try await onATrail().place
        let free = try await engine(at: 14, place, seen: true)
        try await wait { !free.names.isEmpty && !free.inSight.isEmpty }
        let name = try #require(free.names.first)
        let frame = name.frame(in: free.camera, Self.size)
        let there = free.camera.place(at: CGPoint(x: frame.midX, y: frame.midY), in: Self.size)
        let engine = try await engine(at: 14, place)
        engine.hiker(at: there)
        engine.isSeen = true
        try await wait { !engine.inSight.isEmpty }
        let hiker = engine.camera.point(there, in: Self.size)
        #expect(!engine.names.contains { $0.frame(in: engine.camera, Self.size).contains(hiker) })
    }

    /// Far away and back, when the lines there are no longer in memory: they have to be read again.
    @Test func theExactLinesComeBack() async throws {
        let engine = try await engine(at: 14, seen: true)
        try await wait { covers(engine) && engine.pictures.allSatisfy { !$0.isRough } }
        engine.drag(by: CGSize(width: 40_000, height: 0))
        engine.endDrag(speed: .zero)
        try await wait { covers(engine) && engine.pictures.allSatisfy { !$0.isRough } }
        await engine.studio.forget()
        engine.drag(by: CGSize(width: -40_000, height: 0))
        engine.endDrag(speed: .zero)
        try await wait { covers(engine) && engine.pictures.allSatisfy { !$0.isRough } }
    }

    @Test func nothingIsDrawnWhileNobodyLooks() async throws {
        let engine = try await engine(at: 14)
        engine.drag(by: CGSize(width: 40, height: 0))
        engine.endDrag(speed: .zero)
        try await Task.sleep(for: .milliseconds(400))
        #expect(engine.pictures.isEmpty && engine.names.isEmpty)
        engine.isSeen = true
        try await wait { covers(engine) }
        // The last picture stays when the wrist goes down.
        engine.isSeen = false
        #expect(!engine.pictures.isEmpty && !engine.isGliding)
    }

    private func covers(_ engine: MapEngine) -> Bool {
        let step = MapPictureID.step(engine.camera.zoom)
        let needed = Set(MapPictureID.covering(engine.camera, step: step, size: Self.size))
        return !needed.isEmpty && needed.isSubset(of: Set(engine.pictures.map(\.id)))
    }

    // MARK: What is closed

    /// As long as lines have no dashes nobody can tell the parts of a trail.
    @Test(arguments: [5.5, 7.75, 7.875, 9, 9.875, 10, 12.5])
    func whatIsClosedIsRedFromEveryDistance(zoom: Double) async throws {
        let (edition, trails) = try await Self.trails.value
        let map = MapStudio.outlines(await trails.outlines(), at: zoom)
        var looks: [Int: Set<MapTrails.Look>] = [:]
        for line in map.lines {
            for piece in line.pieces {
                for trail in map.trails(of: map.pieces[Int(piece)]) { looks[Int(trail), default: []].insert(line.look) }
            }
        }
        let red: Set<MapTrails.Look> = [.somewhereClosed, .closed]
        var seen = 0
        for (index, hike) in edition.hikes.enumerated() where hike.access.status == .partlyClosed {
            guard let looks = looks[index] else { continue }
            seen += 1
            if zoom < MapPainter.dashes {
                #expect(looks.isSubset(of: red), "\(hike.id)")
            } else {
                #expect(!looks.isDisjoint(with: red), "\(hike.id)")
            }
        }
        #expect(seen > 5)
    }

    // MARK: Trails under a finger

    private func onATrail() async throws -> (index: Int, place: WorldPoint) {
        let edition = try await Self.trails.value.edition
        let index = try #require(edition.hikes.firstIndex { $0.trailMiles > 3 && $0.lines.count == 1 })
        let line = edition.hikes[index].lines[0]
        return (index, WorldPoint(line[line.count / 2]))
    }

    @Test func aTapFindsTheTrailUnderIt() async throws {
        let (index, place) = try await onATrail()
        let engine = try await engine(at: 14, place)
        let middle = CGPoint(x: Self.size.width / 2, y: Self.size.height / 2)
        let id = try await Self.trails.value.edition.hikes[index].id
        #expect(await engine.trails(at: middle, within: 22).contains { $0.id == id })
        // In Lake Michigan there is none.
        let lake = WorldPoint(Coordinate(latitude: 43.5, longitude: -87))
        let other = try await self.engine(at: 14, lake)
        #expect(await other.trails(at: middle, within: 22).isEmpty)
    }

    /// The outlines have a path once, with one trail. From wherever a tap picks a trail it finds the others on its path too.
    @Test func aTapFindsAllTrailsOfASharedPath() async throws {
        let (edition, trails) = try await Self.trails.value
        let near = await trails.outlines().near
        var missed = 0
        for (place, both) in edition.sharedPlaces().prefix(5) {
            let point = WorldPoint(place)
            for zoom in [9.5, 11, 12.5, 13.4, 13.5, 15, 17] {
                let engine = try await engine(at: zoom, point)
                let found = await engine.trails(at: CGPoint(x: 104, y: 124), within: 22).map(\.id)
                #expect(both.allSatisfy(found.contains), "\(zoom) \(place)")
            }
            let ids = near.trails(by: point, within: 30 / MapTrails.earth).map { edition.hikes[$0.trail].id }
            if !both.allSatisfy(ids.contains) { missed += 1 }
        }
        // The lines that are drawn don't have them all.
        #expect(missed > 0)
    }
}

extension Edition {
    /// Places all over the state where two trails with nothing closed use the same path, and which two.
    func sharedPlaces() -> [(place: Coordinate, trails: [Hike.ID])] {
        var owners: [Coordinate: [Hike.ID]] = [:]
        for hike in hikes where hike.access.status == .noClosureListed {
            // Next to each other on both, so that it is no crossing.
            for line in hike.lines {
                for (a, b) in zip(line, line.dropFirst()) where a.distance(to: b) > 30 {
                    let middle = Coordinate(
                        latitude: (a.latitude + b.latitude) / 2, longitude: (a.longitude + b.longitude) / 2)
                    if owners[middle]?.contains(hike.id) != true { owners[middle, default: []].append(hike.id) }
                }
            }
        }
        let all = owners.filter { $0.value.count == 2 }
            .sorted { ($0.key.latitude, $0.key.longitude) < ($1.key.latitude, $1.key.longitude) }
        return stride(from: 0, to: all.count, by: max(all.count / 8, 1)).map { (all[$0].key, all[$0].value) }
    }
}

/// Holds up whoever comes to it until it is opened.
private final class Gate: Sendable {
    private let state = Mutex(false)
    private let semaphore = DispatchSemaphore(value: 0)
    var isReached: Bool { state.withLock(\.self) }

    func pass() {
        state.withLock { $0 = true }
        _ = semaphore.wait(timeout: .now() + 60)
    }
    func open() { semaphore.signal() }
}

extension MapStudio {
    /// Whatever else is asked of it comes after that.
    fileprivate func wait(at gate: Gate) { gate.pass() }
}

/// A newer edition while the map is open, as the iPhone sends it.
@MainActor
final class MapWithANewerEditionTests {
    private static let size = MapDrawingTests.size
    private static let trail = "norway-ridge-pathway"
    private let published: TestEdition
    private let root = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)

    init() throws { published = try TestEdition(daysOldInApp: 10, closedSince: [Self.trail]) }

    isolated deinit {
        published.remove()
        try? FileManager.default.removeItem(at: root)
    }

    private func edition(_ folder: URL) async throws -> Edition {
        let key = try #require(SigningKey(id: "test", base64: published.publicKey))
        return try await Library.onWatch(root: root.appending(path: UUID().uuidString), bundle: folder, key: key)
            .open(isHiking: false)
    }

    @Test func theMapTakesTheNewClosuresAndStaysWhereItIs() async throws {
        let (old, new) = (try await edition(published.inApp), try await edition(published.folder))
        #expect(new.number > old.number)
        let line = try #require(old.outline(Self.trail)?.lines.max { $0.count < $1.count })
        let middle = WorldPoint(line[line.count / 2])
        let keeper = MapTrailsKeeper(MapsOnWatch { [] })
        let engine = MapEngine(
            keeper.studio(for: old, scale: 2), camera: MapCamera(middle: middle, zoom: 12.5), size: Self.size, scale: 2)
        engine.hiker(at: middle)
        engine.follow(zoom: 12.5)
        engine.unnamed = [Self.trail]
        engine.isSeen = true
        func red() throws -> Int {
            try engine.pictures.reduce(0) { sum, picture in
                sum + (try pixels(picture.image).count { $0.red > 200 && $0.green < 180 && $0.blue < 170 })
            }
        }
        try await wait { !engine.inSight.isEmpty && engine.pictures.allSatisfy { !$0.isRough } }
        #expect(try red() == 0)
        // The studio of the old one is busy, so that a tap and a new picture have to wait for it.
        let gate = Gate()
        let studio = engine.studio
        let busy = Task { await studio.wait(at: gate) }
        try await wait { gate.isReached }
        engine.drag(by: CGSize(width: 300, height: 0))
        engine.drag(by: .zero)
        engine.endDrag(speed: .zero)
        engine.follow(zoom: 12.5)
        while engine.isGliding { engine.step(at: ProcessInfo.processInfo.systemUptime + 1) }
        // Then it goes to the nearest zoom that pictures are made for.
        try await Task.sleep(for: .milliseconds(400))
        let camera = engine.camera
        let before = engine.pictures.map(\.image)
        #expect(engine.pictures.allSatisfy { $0.edition == old.number })
        var isAsked = false
        let asked = Task {
            isAsked = true
            return await engine.trails(at: CGPoint(x: 104, y: 124), within: 22)
        }
        // From there on it goes as far as the studio without a break.
        while !isAsked { await Task.yield() }

        engine.use(keeper.studio(for: new, scale: 2))
        gate.open()
        await busy.value
        // Nothing of the old one can be looked up in the new one.
        #expect(engine.edition === new && engine.inSight.isEmpty && engine.names.isEmpty)
        #expect(engine.camera == camera && engine.isFollowing)
        // Also what was asked before is answered by the new one.
        let found = try #require(await asked.value.first { $0.id == Self.trail })
        #expect(found.access.status == .closed)
        try await wait {
            // What was still made for the old one is never shown.
            let old = engine.pictures.filter { $0.edition != new.number }
            #expect(old.allSatisfy { picture in before.contains { $0 === picture.image } })
            return !engine.inSight.isEmpty && old.isEmpty && engine.pictures.allSatisfy { !$0.isRough }
        }
        #expect(engine.inSight.first { $0.trail.id == Self.trail }?.trail.access.status == .closed)
        try await wait { (try? red()) ?? 0 > 100 }
        #expect(engine.camera == camera && engine.isFollowing)
    }

    /// Red on what lies over the map now, if it is there.
    private func red(_ layer: MapLayer) throws -> Int? {
        try layer.picture.map { picture in try pixels(picture.image).count { $0.red > 200 && $0.green < 180 } }
    }

    /// Not for a moment is there a line over the map without what the new edition says is closed on it.
    @Test func nothingOfTheOldOneStaysOverTheMap() async throws {
        let (old, new) = (try await edition(published.inApp), try await edition(published.folder))
        let hike = try #require(try await old.hike(Self.trail))
        let line = try #require(hike.lines.max { $0.count < $1.count })
        let keeper = MapTrailsKeeper(MapsOnWatch { [] })
        let camera = MapCamera(middle: WorldPoint(line[line.count / 2]), zoom: 12.5).onPixels(2)
        let engine = MapEngine(keeper.studio(for: old, scale: 2), camera: camera, size: Self.size, scale: 2)
        let hiking = FullMap.Hiking(map: HikeMap(ground: MapGround(hike), ahead: hike.lines), edition: old.number)
        func sketch(_ edition: Edition) -> MapSketch {
            let question = edition.closures(around: hike, from: old.number, reach: MapSketch.reach)
            return MapScreen.sketch(hiking, keeper.closures(question, in: edition), edition: edition.number)
        }
        func picked(_ edition: Edition) async throws -> MapSketch {
            let lines = try #require(await PickedTrail.lines(of: Self.trail, in: edition))
            return MapSketch(edition: lines.edition, ground: lines.ground, isPicked: true)
        }
        engine.isSeen = true
        engine.hike.show(sketch(old))
        #expect(try red(engine.hike) == 0)
        let (before, after) = (try await picked(old), try await picked(new))
        engine.picked.show(before)
        // One that was tapped waits for its picture, and the map is as it was.
        #expect(engine.picked.picture == nil)
        try await wait { engine.picked.picture != nil }
        // Another one of the old edition is being made when the new one comes.
        engine.drag(by: CGSize(width: 150, height: 0))
        engine.use(keeper.studio(for: new, scale: 2))
        #expect(engine.hike.picture == nil && engine.picked.picture == nil)
        engine.hike.show(sketch(new))
        #expect(try #require(try red(engine.hike)) > 100)
        engine.endDrag(speed: .zero)
        for _ in 0..<20 {
            try await Task.sleep(for: .milliseconds(20))
            #expect(engine.picked.picture == nil && engine.hike.picture?.sketch.edition == new.number)
        }
        engine.picked.show(after)
        try await wait { engine.picked.picture != nil }
        #expect(try #require(try red(engine.picked)) > 100)
        #expect(engine.picked.picture?.sketch.edition == new.number)
    }

    /// A hike from newer trails than those of the watch can have something closed that the map hasn't. However fast the finger is,
    /// that is on the screen with its place.
    @Test func whatOnlyTheHikeKnowsIsNeverLate() async throws {
        let (old, new) = (try await edition(published.inApp), try await edition(published.folder))
        let hike = try #require(try await new.hike(Self.trail))
        let line = try #require(hike.lines.max { $0.count < $1.count })
        let keeper = MapTrailsKeeper(MapsOnWatch { [] })
        let there = WorldPoint(line[line.count / 2])
        // Two screens beside it.
        var camera = MapCamera(middle: there, zoom: 16)
        camera.middle.x += 2 * Self.size.width / camera.world
        for (number, isLate) in [(new.number, false), (old.number, true)] {
            let engine = MapEngine(keeper.studio(for: old, scale: 2), camera: camera, size: Self.size, scale: 2)
            let hiking = FullMap.Hiking(map: HikeMap(ground: MapGround(hike), ahead: hike.lines), edition: number)
            engine.isSeen = true
            engine.hike.show(MapScreen.sketch(hiking, nil, edition: old.number))
            let before = try #require(engine.hike.picture)
            // In one step, so that nothing can come from the background meanwhile.
            engine.drag(by: CGSize(width: 2 * Self.size.width, height: 0))
            let now = try #require(engine.hike.picture)
            #expect((now.image === before.image) == isLate)
            guard !isLate else { continue }
            #expect(now.camera == engine.camera)
            #expect(try #require(try red(engine.hike)) > 100)
        }
    }

    /// A finger that turns back before a picture is ready: what was drawn for elsewhere doesn't take the place of one that has all
    /// that is closed here.
    @Test func whatOnlyTheHikeKnowsStaysWhenTheFingerTurnsBack() async throws {
        let (old, new) = (try await edition(published.inApp), try await edition(published.folder))
        let hike = try #require(try await new.hike(Self.trail))
        let line = try #require(hike.lines.max { $0.count < $1.count })
        let camera = MapCamera(middle: WorldPoint(line[line.count / 2]), zoom: 16)
        let engine = MapEngine(
            MapTrailsKeeper(MapsOnWatch { [] }).studio(for: old, scale: 2), camera: camera, size: Self.size, scale: 2)
        // Seen by nobody it draws no map, so only this layer waits for the studio.
        let hiking = FullMap.Hiking(map: HikeMap(ground: MapGround(hike), ahead: hike.lines), edition: new.number)
        engine.hike.show(MapScreen.sketch(hiking, nil, edition: old.number))
        // At rest nothing is left to do.
        try await Task.sleep(for: .milliseconds(100))
        let before = try #require(engine.hike.picture)
        #expect(try #require(try red(engine.hike)) > 100)
        let gate = Gate()
        let studio = engine.studio
        let busy = Task { await studio.wait(at: gate) }
        try await wait { gate.isReached }
        engine.drag(by: CGSize(width: -2 * Self.size.width, height: 0))
        // One for there is asked for now.
        try await Task.sleep(for: .milliseconds(100))
        #expect(engine.hike.picture?.image === before.image)
        engine.drag(by: .zero)
        gate.open()
        await busy.value
        let end = ContinuousClock.now + .milliseconds(500)
        var others = 0
        while ContinuousClock.now < end {
            if let picture = engine.hike.picture, picture.camera != before.camera { others += 1 }
            await Task.yield()
        }
        #expect(others == 0)
        engine.endDrag(speed: .zero)
        #expect(try #require(try red(engine.hike)) > 100)
    }

    /// The dimmed map has what the new edition closes, and nothing of the old one before. From close up and from farther out,
    /// and also when the wrist goes down while the new pictures are being made.
    @Test(arguments: [12.5, 14], [false, true])
    func theDimmedMapTakesTheNewClosures(zoom: Double, isSeenThen: Bool) async throws {
        let (old, new) = (try await edition(published.inApp), try await edition(published.folder))
        let line = try #require(old.outline(Self.trail)?.lines.max { $0.count < $1.count })
        let keeper = MapTrailsKeeper(MapsOnWatch { [] })
        let camera = MapCamera(middle: WorldPoint(line[line.count / 2]), zoom: zoom).onPixels(2)
        let engine = MapEngine(keeper.studio(for: old, scale: 2), camera: camera, size: Self.size, scale: 2)
        engine.isSeen = true
        try await wait { !engine.inSight.isEmpty && engine.pictures.allSatisfy { !$0.isRough } }
        #expect(try red(engine) == 0)
        let needed = Set(engine.pictures.map(\.id))
        if !isSeenThen { engine.isSeen = false }
        engine.use(keeper.studio(for: new, scale: 2))
        if isSeenThen { engine.isSeen = false }
        #expect(engine.pictures.allSatisfy { $0.edition == new.number })
        try await wait { !engine.pictures.isEmpty }
        // All at once, so the screen changes a single time.
        let images = engine.pictures.map(\.image)
        #expect(Set(engine.pictures.map(\.id)) == needed)
        #expect(engine.pictures.allSatisfy { $0.edition == new.number && !$0.isRough })
        #expect(try red(engine) > 100)
        try await Task.sleep(for: .milliseconds(300))
        #expect(engine.pictures.elementsEqual(images) { $0.image === $1 })
        // And with the wrist up the rest is there too.
        engine.isSeen = true
        try await wait { !engine.inSight.isEmpty }
        #expect(engine.inSight.first { $0.trail.id == Self.trail }?.trail.access.status == .closed)
    }

    /// Up and down again before the new pictures are there.
    @Test func theDimmedMapIsNotLeftEmpty() async throws {
        let (old, new) = (try await edition(published.inApp), try await edition(published.folder))
        let place = WorldPoint(try #require(old.outline(Self.trail)?.lines.first?.first))
        let keeper = MapTrailsKeeper(MapsOnWatch { [] })
        let engine = MapEngine(
            keeper.studio(for: old, scale: 2), camera: MapCamera(middle: place, zoom: 12.5), size: Self.size, scale: 2)
        engine.isSeen = true
        try await wait { !engine.pictures.isEmpty && engine.pictures.allSatisfy { !$0.isRough } }
        let count = engine.pictures.count
        engine.isSeen = false
        engine.use(keeper.studio(for: new, scale: 2))
        engine.isSeen = true
        engine.isSeen = false
        try await wait { engine.pictures.count == count }
        #expect(engine.pictures.allSatisfy { $0.edition == new.number && !$0.isRough })
    }

    /// The first pictures of the new edition are on the map already, but without the trails, which are still being worked out.
    @Test func theDimmedMapGetsTheTrailsThatWereOnTheirWay() async throws {
        let (old, new) = (try await edition(published.inApp), try await edition(published.folder))
        let line = try #require(old.outline(Self.trail)?.lines.max { $0.count < $1.count })
        let gate = Gate()
        let keeper = MapTrailsKeeper(MapsOnWatch { [] }) { edition, before in
            TrailsOnMap(edition, after: before) { edition, places, boxes in
                if edition === new, !gate.isReached { gate.pass() }
                return TrailsOnMap.make(edition, places, boxes)
            }
        }
        let engine = MapEngine(
            keeper.studio(for: old, scale: 2), camera: MapCamera(middle: WorldPoint(line[line.count / 2]), zoom: 12.5),
            size: Self.size, scale: 2)
        engine.isSeen = true
        try await wait { !engine.pictures.isEmpty && engine.pictures.allSatisfy { !$0.isRough } }
        let count = engine.pictures.count
        engine.use(keeper.studio(for: new, scale: 2))
        try await wait {
            gate.isReached && engine.pictures.count == count
                && engine.pictures.allSatisfy { $0.edition == new.number && $0.isRough }
        }
        // Until nothing is being drawn any more.
        try await Task.sleep(for: .milliseconds(200))
        engine.isSeen = false
        gate.open()
        try await wait { engine.pictures.count == count && engine.pictures.allSatisfy { !$0.isRough } }
        #expect(try red(engine) > 100)
    }

    /// The wrist goes down right after the crown, when all that is on the map is from another distance.
    @Test func theDimmedMapIsNotLeftEmptyAfterTheCrown() async throws {
        let (old, new) = (try await edition(published.inApp), try await edition(published.folder))
        let line = try #require(old.outline(Self.trail)?.lines.max { $0.count < $1.count })
        let keeper = MapTrailsKeeper(MapsOnWatch { [] })
        let engine = MapEngine(
            keeper.studio(for: old, scale: 2), camera: MapCamera(middle: WorldPoint(line[line.count / 2]), zoom: 12.5),
            size: Self.size, scale: 2)
        engine.isSeen = true
        try await wait { !engine.pictures.isEmpty && engine.pictures.allSatisfy { !$0.isRough } }
        let before = Set(engine.pictures.map(\.id))
        engine.isCalm = true
        engine.turn(to: 14)
        engine.isSeen = false
        #expect(Set(engine.pictures.map(\.id)).isSubset(of: before))
        engine.use(keeper.studio(for: new, scale: 2))
        #expect(engine.pictures.isEmpty)
        try await wait { !engine.pictures.isEmpty }
        #expect(engine.pictures.allSatisfy { $0.edition == new.number && !$0.isRough && !before.contains($0.id) })
        #expect(try red(engine) > 100)
    }

    /// With the crown to another distance and back, just while a picture of the old edition is being replaced.
    @Test func whatTheCrownInterruptsIsStillReplaced() async throws {
        let (old, new) = (try await edition(published.inApp), try await edition(published.folder))
        let line = try #require(old.outline(Self.trail)?.lines.max { $0.count < $1.count })
        let keeper = MapTrailsKeeper(MapsOnWatch { [] })
        let engine = MapEngine(
            keeper.studio(for: old, scale: 2), camera: MapCamera(middle: WorldPoint(line[line.count / 2]), zoom: 12.5),
            size: Self.size, scale: 2)
        engine.isCalm = true
        engine.isSeen = true
        try await wait { !engine.pictures.isEmpty && engine.pictures.allSatisfy { !$0.isRough } }
        let count = engine.pictures.count
        let first = try #require(
            MapPictureID.covering(
                engine.camera, step: MapPictureID.step(engine.camera.zoom), size: Self.size, margin: 24
            ).first)
        let studio = keeper.studio(for: new, scale: 2)
        let gate = Gate()
        let hold = Task { await studio.wait(at: gate) }
        try await wait { gate.isReached }
        // The first new picture is asked for, and nobody wants it once it is there.
        engine.use(studio)
        for _ in 0..<20 { await Task.yield() }
        engine.turn(to: 14)
        gate.open()
        await hold.value
        // They are made one after another: with one of the next zoom there, the first has come and was put aside.
        let start = ContinuousClock.now
        while engine.pictures.allSatisfy({ $0.id.step == first.step }), ContinuousClock.now - start < .seconds(30) {
            await Task.yield()
        }
        #expect(engine.pictures.contains { $0.id.step != first.step })
        #expect(engine.pictures.contains { $0.id == first && $0.edition == old.number })
        engine.turn(to: 12.5)
        try await wait {
            engine.pictures.count == count
                && engine.pictures.allSatisfy { $0.edition == new.number && !$0.isRough }
        }
        #expect(try red(engine) > 100)
    }

    private func red(_ engine: MapEngine) throws -> Int {
        try engine.pictures.reduce(0) { sum, picture in
            sum + (try pixels(picture.image).count { $0.red > 200 && $0.green < 180 && $0.blue < 170 })
        }
    }

    /// Nobody looks while it comes. Once somebody does the old pictures go.
    @Test func whatComesWithTheWristDownIsThereWhenItIsUp() async throws {
        let (old, new) = (try await edition(published.inApp), try await edition(published.folder))
        let place = WorldPoint(try #require(old.outline(Self.trail)?.lines.first?.first))
        let keeper = MapTrailsKeeper(MapsOnWatch { [] })
        let engine = MapEngine(
            keeper.studio(for: old, scale: 2), camera: MapCamera(middle: place, zoom: 11), size: Self.size, scale: 2)
        engine.isSeen = true
        try await wait { !engine.pictures.isEmpty && engine.pictures.allSatisfy { !$0.isRough } }
        let before = engine.pictures.map(\.image)
        engine.isSeen = false
        engine.use(keeper.studio(for: new, scale: 2))
        engine.isSeen = true
        try await wait {
            !engine.pictures.isEmpty
                && engine.pictures.allSatisfy { picture in !picture.isRough && !before.contains { $0 === picture.image }
                }
        }
    }

    /// What is worked out for the old one ends, and only then that for the new one begins.
    @Test func theOutlinesOfTheOldOneAreGivenUp() async throws {
        let (old, new) = (try await edition(published.inApp), try await edition(published.folder))
        let hasBegun = Mutex(false)
        let keeper = MapTrailsKeeper(MapsOnWatch { [] }) { edition, before in
            TrailsOnMap(edition, after: before) { edition, places, boxes in
                hasBegun.withLock { $0 = true }
                // The old ones are still worked out when the new edition comes, however fast this Mac is.
                if edition === old { for _ in 0..<2000 where !Task.isCancelled { usleep(5000) } }
                return TrailsOnMap.make(edition, places, boxes)
            }
        }
        let first = await keeper.studio(for: old, scale: 2).trails
        let asked = Task { await first.outlines() }
        try await wait { hasBegun.withLock(\.self) }
        let next = await keeper.studio(for: new, scale: 2).trails
        #expect(await !next.outlines().near.lines.isEmpty)
        #expect(await asked.value.near.lines.isEmpty)
        #expect(await first.ready == nil)
        // The same edition again has them already.
        #expect(await keeper.studio(for: new, scale: 2).trails === next)
    }

    @Test func theCardStaysWithItsTrail() async throws {
        let (old, new) = (try await edition(published.inApp), try await edition(published.folder))
        let hikes = try ["cedar-run-nature-trail", Self.trail].map { try #require(old.outline($0)) }
        var picked = try #require(PickedTrail(hikes, of: old))
        picked.showNext(of: old)
        picked.take(try #require(await PickedTrail.lines(of: Self.trail, in: old)))
        #expect(picked.trail == Self.trail && picked.lines(over: old) != nil)
        // The line of the old edition is never on the map of the new one: it is green.
        #expect(picked.lines(over: new) == nil)
        let followed = try #require(picked.followed(to: new))
        #expect(followed.trail == Self.trail && followed.trails == picked.trails && followed.index == 1)
        #expect(followed.lines(over: new)?.ground.hike?.access.status == .closed)
        // What was still being read for the old one comes too late.
        var late = followed
        late.take(try #require(await PickedTrail.lines(of: Self.trail, in: old)))
        #expect(late.lines(over: new)?.ground.hike?.access.status == .closed)
    }

    @Test func theCardGoesWithATrailThatIsGone() async throws {
        let new = try await edition(published.folder)
        let there = try #require(new.outline(Self.trail))
        var gone = there
        gone.id = "a-trail-that-was-there"
        var picked = try #require(PickedTrail([gone, there], of: new))
        #expect(picked.followed(to: new) == nil)
        // The others on the path can go without it.
        picked.showNext(of: new)
        let left = try #require(picked.followed(to: new))
        #expect(left.trails == [Self.trail] && left.trail == Self.trail)
        #expect(PickedTrail([], of: new) == nil)
    }
}

/// The files of the map are opened while the map is there already.
@MainActor
struct MapFilesInTheBackgroundTests {
    /// Stands in for files that take long.
    private final class Slow: Sendable {
        private let state = Mutex((asked: 0, wasOnMain: false))
        let go = DispatchSemaphore(value: 0)
        var asked: Int { state.withLock(\.asked) }
        var wasOnMain: Bool { state.withLock(\.wasOnMain) }

        func find() -> [URL] {
            state.withLock { $0 = ($0.asked + 1, $0.wasOnMain || pthread_main_np() != 0) }
            // Were it the main thread, nobody could end this.
            if pthread_main_np() == 0 { _ = go.wait(timeout: .now() + 60) }
            return [MapDrawingTests.file]
        }
    }

    @Test func theMapDoesntWaitForItsFiles() async throws {
        let slow = Slow()
        let maps = MapsOnWatch { slow.find() }
        let keeper = MapTrailsKeeper(maps)
        let edition = try await Library.inTheApp().open(isHiking: false)
        let camera = MapCamera(middle: MapDrawingTests.falls, zoom: 11)
        func engine() -> MapEngine {
            let engine = MapEngine(
                keeper.studio(for: edition, scale: 2), camera: camera, size: MapDrawingTests.size, scale: 2)
            engine.isSeen = true
            return engine
        }
        let first = engine()
        #expect(maps.open == nil)
        // The trails are there, on plain land.
        try await wait { !first.pictures.isEmpty && first.pictures.allSatisfy { !$0.isRough } }
        #expect(slow.asked == 1 && maps.open == nil && first.pictures.allSatisfy { $0.land == 0 })
        func colors() throws -> Int {
            try first.pictures.map { Set(try pixels($0.image).map { [$0.red, $0.green, $0.blue] }).count }.max() ?? 0
        }
        let plain = try colors()
        slow.go.signal()
        try await wait { first.pictures.allSatisfy { $0.land == 1 && !$0.isRough } }
        #expect(try colors() > plain)
        // They stay open for the next time, without their tiles.
        let open = try #require(maps.open)
        #expect(open.bytes > 0)
        first.isSeen = false
        keeper.forget()
        #expect(open.bytes == 0)
        let second = engine()
        try await wait { !second.pictures.isEmpty }
        #expect(second.pictures.allSatisfy { $0.land == 1 })
        // Once for the second map, and once for this.
        slow.go.signal()
        slow.go.signal()
        #expect(await maps.files() === open)
        #expect(!slow.wasOnMain)
    }
}

/// Points are left out where nobody can see the difference, and nowhere else.
@MainActor
struct FewerPointsTests {
    /// The end of a way there and back is where it began, or so near that it makes no difference.
    @Test(arguments: [0, 1e-9, 0.001, 0.1])
    func aWayThereAndBackStays(apart: Double) {
        for end in [CGPoint(x: 90, y: 50), CGPoint(x: 50, y: 90), CGPoint(x: 80, y: 20)] {
            let line = [CGPoint(x: 50, y: 50), end, CGPoint(x: 50 + apart, y: 50)]
            let strokes = MapGround.Lines([line]).strokes(
                in: .identity, size: CGSize(width: 200, height: 200), isWhole: true)
            let box = strokes.reduce(CGRect.null) { $0.union($1.path.boundingBox) }
            // Out to its end, both ways.
            #expect(abs(box.width - abs(end.x - 50)) <= 0.15, "\(apart) \(end) \(box)")
            #expect(abs(box.height - abs(end.y - 50)) <= 0.15, "\(apart) \(end) \(box)")
        }
    }

    @Test func aClosedSpurIsRed() throws {
        let place = Coordinate(latitude: 45, longitude: -84)
        let end = Coordinate(latitude: 45.002, longitude: -84.001)
        let sketch = MapSketch(edition: 0, ground: MapGround(nil, from: place), closedByOthers: [[place, end, place]])
        let picture = try #require(
            MapPainter(scale: 1).picture(
                of: sketch, at: MapCamera(middle: WorldPoint(place), zoom: 15), CGSize(width: 200, height: 240),
                margin: 0))
        #expect(try pixels(picture).count { $0.red > 200 && $0.green < 180 } > 100)
    }
}

@MainActor
struct PickedTrailTests {
    private func isDrawn(_ lines: MapGround.Lines, _ ground: MapGround) -> Bool {
        let scale = 200 / max(ground.box.width, ground.box.height, 1)
        let all = CGAffineTransform(scaleX: scale, y: scale).translatedBy(x: -ground.box.minX, y: -ground.box.minY)
        return !lines.path(in: all, size: CGSize(width: 208, height: 248)).isEmpty
    }

    /// A trail that was tapped lies over the red of the map. So nothing of it is there until all that is closed on its path
    /// is known, whatever its own record says.
    @Test func nothingCoversAClosureWhileItIsRead() async throws {
        let edition = try await Library.inTheApp().open(isHiking: false)
        for hike in edition.hikes where hike.access.status != .closed {
            let picked = try #require(PickedTrail([hike], of: edition))
            #expect(picked.lines(over: edition) == nil, "\(hike.id)")
        }
        // One that is closed as a whole can only be red.
        let shut = try #require(edition.hikes.first { $0.access.status == .closed })
        var picked = try #require(PickedTrail([shut, edition.hikes[0]], of: edition))
        let ground = try #require(picked.lines(over: edition)?.ground)
        #expect(isDrawn(ground.closed, ground) && !isDrawn(ground.walk, ground))
        // The next one on the path waits again, also when that of the one before comes late.
        let late = try #require(await PickedTrail.lines(of: shut.id, in: edition))
        picked.showNext(of: edition)
        picked.take(late)
        #expect(picked.lines(over: edition) == nil)
        // Once it is read, the closed part is there.
        let partly = edition.hikes.filter { $0.access.status == .partlyClosed }
        let id = try #require(partly.first { $0.id == "high-country-pathway" } ?? partly.first).id
        let full = try #require(await PickedTrail.lines(of: id, in: edition)).ground
        #expect(isDrawn(full.closed, full))
    }

    /// Where that can't be read nothing of the trail is drawn at all: only its own green line could be.
    @Test func nothingCoversAClosureThatCantBeRead() async throws {
        let shared = try #require(try await Library.inTheApp().open(isHiking: false).sharedPlaces().first)
        let published = try TestEdition(closedSince: [shared.trails[1]])
        defer { published.remove() }
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: root) }
        let key = try #require(SigningKey(id: "test", base64: published.publicKey))
        let edition = try await Library.onWatch(root: root, bundle: published.folder, key: key).open(isHiking: false)
        let hike = try #require(try await edition.hike(shared.trails[0]))
        #expect(await PickedTrail.lines(of: hike, in: edition)?.closedByOthers.isEmpty == false)
        try removeTrails(of: published, root)
        #expect(await PickedTrail.lines(of: hike, in: edition) == nil)
    }

    /// Two trails can share a path, and only one of them says that it is closed there. The line of the other covers that.
    @Test func whatAnotherTrailSaysIsClosedStaysRed() async throws {
        let (ground, line) = try await open()
        #expect(try red(ground, []) == 0)
        #expect(try red(ground, [line]) > 50)
    }

    private func removeTrails(of published: TestEdition, _ root: URL) throws {
        for folder in [published.folder, root] {
            for path in try FileManager.default.subpathsOfDirectory(atPath: folder.path)
            where path.split(separator: "/").last?.hasPrefix("trails-") == true {
                try FileManager.default.removeItem(at: folder.appending(path: path))
            }
        }
    }

    private func open() async throws -> (ground: MapGround, line: [Coordinate]) {
        let edition = try await Library.inTheApp().open(isHiking: false)
        let open = try #require(
            edition.hikes.first { $0.access.status == .noClosureListed && ($0.lines.first?.count ?? 0) > 20 })
        let hike = try #require(try await edition.hike(open.id))
        return (MapGround(hike), try #require(hike.lines.max { $0.count < $1.count }))
    }

    private func dots(
        _ ground: MapGround, _ closed: [[Coordinate]], isPicked: Bool = false
    ) throws -> [(red: UInt8, green: UInt8, blue: UInt8)] {
        let line = try #require(ground.hike?.lines.max { $0.count < $1.count })
        let camera = MapCamera(middle: WorldPoint(line[line.count / 2]), zoom: 14)
        let map = MapSketch(edition: 0, ground: ground, isPicked: isPicked, closedByOthers: closed)
        return try pixels(
            #require(
                MapPainter(scale: 1).picture(of: map, at: camera, CGSize(width: 200, height: 240), margin: 0)))
    }

    private func red(_ ground: MapGround, _ closed: [[Coordinate]]) throws -> Int {
        try dots(ground, closed, isPicked: true).count { $0.red > 150 && $0.green < 120 && $0.blue < 120 }
    }
}

@MainActor
private func wait(at line: SourceLocation = #_sourceLocation, _ done: () -> Bool) async throws {
    for _ in 0..<600 {
        if done() { return }
        try await Task.sleep(for: .milliseconds(50))
    }
    Issue.record("Never happened", sourceLocation: line)
}

func pixels(_ image: CGImage) throws -> [(red: UInt8, green: UInt8, blue: UInt8)] {
    let (width, height) = (image.width, image.height)
    var bytes = [UInt8](repeating: 0, count: width * height * 4)
    try bytes.withUnsafeMutableBytes {
        let context = try #require(
            CGContext(
                data: $0.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
    }
    return stride(from: 0, to: bytes.count, by: 4).map { (bytes[$0], bytes[$0 + 1], bytes[$0 + 2]) }
}

/// The card at the bottom has room for its words with every text size, on every watch.
@MainActor
struct MapCardTests {
    /// 40, 41, 42, 44, 45, 46 and 49 mm.
    private nonisolated static let screens = [
        (162.0, 197.0), (176, 215), (187, 223), (184, 224), (198, 242), (208, 248), (205, 251), (211, 257),
    ].map { WatchScreen(size: CGSize(width: $0.0, height: $0.1)) }

    private static let sizes = [DynamicTypeSize.large, .xLarge, .xxxLarge, .accessibility1, .accessibility5]

    private func card(_ hike: Hike, _ screen: WatchScreen, _ size: DynamicTypeSize, away: Double? = 12_000) throws
        -> CGImage
    {
        let margin = screen.between(5, 7)
        let card = MapCard(
            hike: hike, away: away, index: 1, count: 12, corner: screen.corner - margin, open: {}, next: {}, close: {}
        )
        .environment(\.screen, screen).environment(\.dynamicTypeSize, size)
        .frame(width: screen.width - 2 * margin)
        return try #require(ImageRenderer(content: card).cgImage)
    }

    /// Those with the longest names, and the ones with the most to say.
    private func hikes() async throws -> [Hike] {
        let all = try await Library.inTheApp().open(isHiking: false).hikes
        let long = all.sorted { $0.name.count > $1.name.count }.prefix(3)
        let shut = all.filter { $0.access.status == .partlyClosed }.max { $0.name.count < $1.name.count }
        let land = all.filter { $0.mayBePrivate != nil }.max { $0.name.count < $1.name.count }
        return long + [try #require(shut), try #require(land), try #require(all.min { $0.name.count < $1.name.count })]
    }

    @Test(arguments: Self.screens) func theCardStaysClearOfTheClock(screen: WatchScreen) async throws {
        for hike in try await hikes() {
            var last = 0
            for size in Self.sizes {
                let height = try card(hike, screen, size).height
                let top = screen.height - screen.between(5, 7) - Double(height)
                #expect(top > screen.clock.maxY + 4, "\(hike.name) \(size)")
                #expect(height >= last, "\(hike.name) \(size)")
                last = height
            }
        }
    }

    /// Its corners are as round as those of the screen.
    @Test(arguments: Self.screens) func noCornerCutsIntoTheCard(screen: WatchScreen) async throws {
        for hike in try await hikes() {
            for size in Self.sizes {
                let picture = try card(hike, screen, size)
                let box = CGRect(x: 0, y: 0, width: picture.width, height: picture.height)
                let corner = min(screen.corner - screen.between(5, 7), box.height / 2)
                let whole = CGPath(
                    roundedRect: box.insetBy(dx: 1, dy: 1), cornerWidth: corner - 1, cornerHeight: corner - 1,
                    transform: nil)
                let dots = try pixels(picture)
                #expect(dots.contains { $0.green > 150 })
                let cut = dots.indices.filter { index in
                    let place = CGPoint(
                        x: Double(index % picture.width) + 0.5, y: Double(index / picture.width) + 0.5)
                    return max(dots[index].red, dots[index].green) > 90 && !whole.contains(place)
                }
                #expect(cut.isEmpty, "\(hike.name) \(size)")
            }
        }
    }
}

struct MapWordsTests {
    @Test func nobodyIsTenFeetAway() {
        #expect(MapWords.away(12) == MapWords.away(29.9) && MapWords.away(31) != MapWords.away(29.9))
        #expect(MapWords.away(3000) == Units.far(3000))
    }

    @Test func whatVoiceOverSaysOfTheMap() {
        #expect(
            MapWords.sight(isAroundYou: true, town: "Paradise", across: 1609, isAll: false).hasPrefix("Around you, "))
        #expect(
            MapWords.sight(isAroundYou: false, town: "Paradise", across: 1609, isAll: false).hasPrefix(
                "Near Paradise, "))
        #expect(MapWords.sight(isAroundYou: false, town: nil, across: 1609, isAll: false).hasSuffix(" across"))
        #expect(MapWords.sight(isAroundYou: true, town: nil, across: 800_000, isAll: true) == "All of Michigan")
    }

    /// The same words as in the lists.
    @Test func theCardSaysHowLongATrailIs() async throws {
        let edition = try await Library.inTheApp().open(isHiking: false)
        let hike = edition.hikes[0]
        let walk = try #require(hike.walk)
        #expect(
            MapCardText(hike).length.hasPrefix("~") && MapCardText(hike).length.hasSuffix(Units.long(miles: walk.miles))
        )
        // A trail system's total never reads as the length of a hike.
        let system = try #require(edition.hikes.first { $0.walk == nil && $0.shape != .oneWay })
        #expect(MapCardText(system).length.hasSuffix(" of trails"))
        let shut = try #require(edition.hikes.first { $0.access.status == .closed })
        #expect(MapTrailName(shut).note != nil)
    }
}
