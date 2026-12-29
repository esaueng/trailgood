import CoreGraphics
import Foundation
import Testing
import TrailKit

@testable import TrailGoodWatch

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
        let (edition, trails) = try await Self.trails.value
        let studio = MapStudio(
            files: MapFiles([MapDrawingTests.file]), trails: trails, names: edition.hikes.map(MapTrailName.init),
            scale: 2)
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

    private func wait(at line: SourceLocation = #_sourceLocation, _ done: () -> Bool) async throws {
        for _ in 0..<600 {
            if done() { return }
            try await Task.sleep(for: .milliseconds(50))
        }
        Issue.record("Never happened", sourceLocation: line)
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
        #expect(await engine.trails(at: middle, within: 22).contains(index))
        // In Lake Michigan there is none.
        let lake = WorldPoint(Coordinate(latitude: 43.5, longitude: -87))
        let other = try await self.engine(at: 14, lake)
        #expect(await other.trails(at: middle, within: 22).isEmpty)
    }
}

struct PickedTrailTests {
    /// The outlines only know that something is closed. Nothing may look like a way to follow until it is known where.
    @Test func aClosedPartNeverLooksLikeTheWalk() async throws {
        let edition = try await Library.inTheApp().open(isHiking: false)
        let window = CGSize(width: 208, height: 248)
        func isDrawn(_ lines: MapGround.Lines, _ ground: MapGround) -> Bool {
            let scale = 200 / max(ground.box.width, ground.box.height, 1)
            let all = CGAffineTransform(scaleX: scale, y: scale)
                .translatedBy(x: -ground.box.minX, y: -ground.box.minY)
            return !lines.path(in: all, size: window).isEmpty
        }
        let partly = edition.hikes.filter { [.partlyClosed, .rerouted].contains($0.access.status) }
        #expect(!partly.isEmpty)
        for hike in partly {
            let ground = MapGround(pickedOutline: hike)
            #expect(!isDrawn(ground.walk, ground) && !isDrawn(ground.other, ground))
        }
        let shut = try #require(edition.hikes.first { $0.access.status == .closed })
        let ground = MapGround(pickedOutline: shut)
        #expect(isDrawn(ground.closed, ground) && !isDrawn(ground.walk, ground))
        // Once it is read, the closed part is there.
        let id = try #require(partly.first { $0.id == "high-country-pathway" } ?? partly.first).id
        let full = MapGround(try await edition.hike(id))
        #expect(isDrawn(full.closed, full))
    }
}

struct MapWordsTests {
    @Test func nobodyIsTenFeetAway() {
        #expect(MapWords.away(12) == "You’re here")
        #expect(MapWords.away(29.9) == "You’re here")
        #expect(MapWords.away(3000).hasSuffix(" away"))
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
        #expect(MapCardText(hike, away: nil).summary == hike.summary && MapCardText(hike, away: nil).away == nil)
        #expect(MapCardText(hike, away: 5).away == "You’re here")
        let shut = try #require(edition.hikes.first { $0.access.status == .closed })
        #expect(MapTrailName(shut).note != nil)
    }
}
