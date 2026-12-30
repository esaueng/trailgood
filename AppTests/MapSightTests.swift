import CoreGraphics
import Foundation
import Testing

@testable import TrailKit

/// Which trails are on a part of the map: any part of their lines, as the map draws them.
struct MapSightTests {
    private static func sight(_ latitude: Double, _ longitude: Double, _ zoom: Double, turned: Double = 0) -> MapSight {
        MapSight(
            view: MapPose(
                middle: Coordinate(latitude: latitude, longitude: longitude), zoom: zoom, direction: turned),
            size: CGSize(width: 402, height: 720))
    }

    /// The trails that come with the app.
    private static let edition = Task {
        let pack = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "Pack/Trails", directoryHint: .isDirectory)
        let root = URL.temporaryDirectory.appending(path: "Sight-\(UUID())", directoryHint: .isDirectory)
        return try await Library.inApp(root: root, bundle: pack).library.open(isHiking: false)
    }

    /// Places on the screen, points right of its middle and below it.
    private static func line(_ places: [(Double, Double)], on sight: MapSight) -> [Coordinate] {
        places.map { sight.view.moved(by: CGPoint(x: $0.0, y: $0.1)).middle }
    }

    @Test(arguments: [0, 33, 180])
    func aLineIsSeenWhereverItComesBy(turned: Double) {
        let sight = Self.sight(45.776, -84.774, 15, turned: turned)
        func shows(_ places: (Double, Double)...) -> Bool { sight.shows(Self.line(places, on: sight)) }
        #expect(shows((0, 0), (10, 10)))
        // Right across it, with no point on it.
        #expect(shows((-5000, -20), (5000, 30)))
        #expect(shows((0, -3000), (0, 3000)))
        // Over a corner only, and just past it.
        #expect(shows((100, -480), (300, -180)))
        #expect(!shows((190, -500), (390, -200)))
        #expect(!shows((-5000, -400), (5000, -400)))
        #expect(!shows((300, 0), (300, 100), (900, 100)))
        #expect(!sight.shows([Coordinate]()))
        #expect(abs(sight.away([Self.line([(-500, 40), (500, 40)], on: sight)]) - 40) < 0.1)
    }

    /// Close in the mark of a trail is mostly somewhere else, and the trail is still on the map.
    @Test func aTrailIsOnTheMapWithoutItsMark() async throws {
        let edition = try await Self.edition.value
        let sight = Self.sight(45.7760, -84.7741, 16.2)
        let here = sight.trails(of: edition)
        #expect(here.isSuperset(of: ["frog-pond-trail", "the-headlands-trails"]))
        #expect(here.allSatisfy { !(edition.outline($0)?.mark.map(sight.shows) ?? false) })
        // Out on Lake Michigan there is none.
        #expect(Self.sight(44, -87, 13).trails(of: edition).isEmpty)
        #expect(Self.sight(44, -87, 10).trails(of: edition).isEmpty)
    }

    /// Nothing is left out by looking at the boxes first, nor by the squares it is read in.
    @Test(arguments: [(45.7760, -84.7741), (45.0083, -84.6637), (45.3439, -83.5906)], [13.0, 15.5, 17])
    func theLinesOnTheMapAreAllCounted(place: (Double, Double), zoom: Double) async throws {
        let edition = try await Self.edition.value
        let sight = Self.sight(place.0, place.1, zoom, turned: 20)
        var expected: Set<Hike.ID> = []
        for region in ["straits", "northeast-michigan", "grand-traverse", "au-sable"] {
            for hike in try await edition.hikes(in: region) where hike.lines.contains(where: sight.shows) {
                expected.insert(hike.id)
            }
        }
        #expect(!expected.isEmpty && sight.trails(of: edition) == expected)
    }

    @Test func fartherOutItIsByTheOutlines() async throws {
        let edition = try await Self.edition.value
        let sight = Self.sight(45.5, -84.5, 9)
        #expect(
            sight.trails(of: edition)
                == Set(
                    edition.hikes.filter { $0.lines.contains(where: sight.shows) || sight.shows($0.mark!) }.map(\.id)))
        #expect(Self.sight(45, -86.3, 5).trails(of: edition).count == edition.hikes.count)
    }

    /// The map finds what is in a box, and its corners are 31 points away.
    @Test func aFingerReachesEquallyFarAllAround() {
        let finger = CGPoint(x: 100, y: 200)
        func away(_ places: (Double, Double)...) -> Double? {
            Finger.away([places.map { CGPoint(x: 100 + $0.0, y: 200 + $0.1) }], from: finger)
        }
        #expect(away((20, 20), (60, 20)) == nil)
        #expect(away((0, 44), (44, 0)) == nil)
        #expect(away((-50, 21), (50, 21)) == 21)
        #expect(away((15, 15), (60, 15)).map { abs($0 - 21.2) < 0.1 } == true)
        #expect(away() == nil)
        for box in Finger.boxes(around: finger) {
            #expect(abs(hypot(box.width, box.height) / 2 - Finger.reach) < 0.001)
            #expect(box.midX == finger.x && box.midY == finger.y)
        }
    }

    // MARK: How far the map goes

    private static let seen = CGSize(width: 402, height: 700)
    private static let shift = CGPoint(x: 0, y: -40)
    private static let inTheMiddle = MapPose(
        middle: Coordinate(latitude: 44.8, longitude: -86), zoom: 9, direction: 0)

    private static func kept(_ latitude: Double, _ longitude: Double, _ zoom: Double, turned: Double = 0) -> MapPose {
        MapPose(middle: Coordinate(latitude: latitude, longitude: longitude), zoom: zoom, direction: turned)
            .kept(from: inTheMiddle, seeing: seen, shift: shift, least: 5)
    }

    @Test func insideMichiganTheMapGoesWhereItIsMoved() {
        for (latitude, longitude, zoom) in [(44.5, -85.0, 9.0), (46.6, -88.5, 12.0), (42.3, -83.2, 16.0)] {
            let pose = MapPose(
                middle: Coordinate(latitude: latitude, longitude: longitude), zoom: zoom, direction: 30)
            #expect(pose.kept(from: pose, seeing: Self.seen, shift: Self.shift, least: 5) == pose)
        }
    }

    /// Wherever a finger wants it, a good part of what can be seen is Michigan, and it stays there when it is let go.
    @Test(arguments: [5.0, 7, 10, 15], [0.0, 40, 270])
    func theMapStaysAtMichigan(zoom: Double, turned: Double) {
        for (latitude, longitude) in [(60.0, -85.0), (20, -85), (45, -120), (45, -40), (10, 10)] {
            let pose = Self.kept(latitude, longitude, zoom, turned: turned)
            #expect(pose.zoom == zoom && pose.direction == turned)
            let middle = pose.moved(by: Self.shift).middle
            #expect((Michigan.sw.latitude...Michigan.ne.latitude).contains(middle.latitude))
            #expect((Michigan.sw.longitude...Michigan.ne.longitude).contains(middle.longitude))
            let again = pose.kept(from: pose, seeing: Self.seen, shift: Self.shift, least: 5)
            #expect(hypot(again.x - pose.x, again.y - pose.y) * 512 * exp2(zoom) < 1)
        }
    }

    @Test func itGoesNoFartherOutThanAllOfMichigan() {
        #expect(Self.kept(44.5, -85, 2).zoom == 5)
        #expect(Self.kept(44.5, -85, 4.9995).zoom == 4.9995)
    }

    /// The sheet went down while the map was at its edge, or as far out as it goes. More of it can be seen since, so by the
    /// rules it would have to be somewhere else, and it jumped there as soon as a finger moved it a little.
    @Test(arguments: [0.0, 40]) func aTouchMovesNothingElse(turned: Double) {
        let least = 6.0
        func kept(_ pose: MapPose, from now: MapPose) -> MapPose {
            pose.kept(from: now, seeing: Self.seen, shift: Self.shift, least: least)
        }
        for (latitude, longitude, zoom) in [(48.6, -85.0, 7.0), (45, -92, 8), (44.8, -86, 5.4), (49, -80, 5.4)] {
            let now = MapPose(
                middle: Coordinate(latitude: latitude, longitude: longitude), zoom: zoom, direction: turned)
            #expect(kept(now, from: now) == now)
            // Back in it goes with the finger, and beyond it goes no farther.
            let back = now.offset(to: Self.inTheMiddle.middle)
            let long = max(hypot(back.x, back.y), 1)
            let inside = now.moved(by: CGPoint(x: back.x / long * 5, y: back.y / long * 5))
            #expect(kept(inside, from: now) == inside)
            for side in [CGPoint(x: 300, y: 0), CGPoint(x: -300, y: 0), CGPoint(x: 0, y: 300), CGPoint(x: 0, y: -300)] {
                let next = kept(now.moved(by: side), from: now)
                #expect(next.zoom == now.zoom)
                #expect(kept(next, from: next) == next)
            }
            var farther = now
            farther.zoom -= 1
            #expect(kept(farther, from: now).zoom == min(least, zoom) || zoom - 1 > least)
            // Zoomed under the fingers it doesn't leap either.
            farther.zoom = now.zoom - 0.02
            if farther.zoom > least { #expect(now.isNext(to: kept(farther, from: now))) }
        }
    }

    /// MapLibre says of a turned map that two fingers want it much farther out than they do, and then it was held where it was
    /// as if it were at its limit.
    @Test func aTurnedMapIsAsCloseAsTheFingersWantIt() {
        let size = CGSize(width: 400, height: 870)
        #expect(MapPose.closerThanTold(size, turned: 0) == 0)
        for turned in [180.0, 360] { #expect(abs(MapPose.closerThanTold(size, turned: turned)) < 1e-9) }
        for turned in [90.0, 270] {
            #expect(abs(MapPose.closerThanTold(size, turned: turned) - log2(870 / 400)) < 1e-9)
        }
        // Seen in the log of a map under two fingers.
        #expect(abs(MapPose.closerThanTold(size, turned: 44) - 1.16) < 0.01)
        #expect(abs(MapPose.closerThanTold(size, turned: 316) - MapPose.closerThanTold(size, turned: 44)) < 1e-9)
        #expect(MapPose.closerThanTold(.zero, turned: 30) == 0)
    }

    /// At its limits a map under two fingers never turned: that they also moved apart was asked last, and only that was done.
    @Test func atItsLimitsTheMapDoesAllThatTheFingersDoAtOnce() {
        let now = MapPose(middle: Coordinate(latitude: 44.8, longitude: -86), zoom: 6, direction: 350)
        var (turned, closer, pushed) = (now, now, now)
        turned.direction = 10
        closer = closer.moved(by: CGPoint(x: 5, y: 9))
        closer.zoom = 6.1
        pushed = pushed.moved(by: CGPoint(x: -20, y: 3))
        // A full turn more or less is no turn.
        closer.direction = -10
        for all in [
            turned.with(closer, insteadOf: now).with(pushed, insteadOf: now),
            closer.with(turned, insteadOf: now).with(pushed, insteadOf: now),
            closer.with(pushed, insteadOf: now).with(turned, insteadOf: now),
        ] {
            #expect(all.direction == 10 && all.zoom == 6.1)
            #expect(abs(all.x - (closer.x + pushed.x - now.x)) < 1e-12)
            #expect(abs(all.y - (closer.y + pushed.y - now.y)) < 1e-12)
        }
        // Asked again before the map has moved, it is the same turn and the same zoom, and not twice as much.
        #expect(turned.with(turned, insteadOf: now) == turned)
        #expect(closer.with(closer, insteadOf: now).zoom == 6.1)
    }

    /// A flick that would leave Michigan put the map somewhere else from one picture to the next.
    @Test(arguments: [6.0, 11], [0.0, 30])
    func itGoesOnlyAStepAtOnce(zoom: Double, turned: Double) {
        let pose = MapPose(middle: Coordinate(latitude: 44.5, longitude: -85), zoom: zoom, direction: turned)
        #expect(pose.isNext(to: pose))
        #expect(pose.isNext(to: pose.moved(by: CGPoint(x: 20, y: -20))))
        #expect(!pose.isNext(to: pose.moved(by: CGPoint(x: 30, y: 30))))
        #expect(!pose.isNext(to: pose.moved(by: CGPoint(x: 0, y: -400))))
        var closer = pose
        closer.zoom += 0.1
        #expect(pose.isNext(to: closer))
        closer.zoom += 0.4
        #expect(!pose.isNext(to: closer) && !closer.isNext(to: pose))
    }

    // MARK: Two fingers

    /// They tremble, and MapLibre adds that up.
    @Test func theMapDoesNotTurnByAccident() {
        var twist = Twist()
        for _ in 0..<200 {
            twist.add(1.5)
            twist.add(-1.5)
        }
        for _ in 0..<15 { twist.add(1) }
        #expect(!twist.isMeant)
    }

    @Test(arguments: [1.0, -1]) func itTurnsOnceTheFingersMeanIt(way: Double) {
        var twist = Twist()
        for _ in 0..<25 { twist.add(way) }
        #expect(twist.isMeant)
        // And back again, until they are lifted.
        for _ in 0..<25 { twist.add(-way) }
        #expect(twist.isMeant)
    }
}
