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
        func closer(_ turned: Double) -> Double { MapPose.closerThanTold(size, turned: turned) }
        for turned in [0.0, 90, 180, 270, 360] { #expect(abs(closer(turned)) < 1e-9) }
        // As MapLibre does it, which isn't the same to the left and to the right.
        for (turned, levels) in [(14.0, 0.136), (44, 1.097), (316, 1.143), (346, 0.929)] {
            #expect(abs(closer(turned) - levels) < 0.002, "\(turned)°")
        }
        #expect(MapPose.closerThanTold(.zero, turned: 30) == 0)
    }

    private static let now = MapPose(middle: Coordinate(latitude: 44.8, longitude: -86), zoom: 6, direction: 350)
    private static let pushed = now.moved(by: CGPoint(x: -20, y: 3))
    /// Where on the screen a place of the map was, and where it is.
    private static func moves(_ place: CGPoint, _ look: MapPose) -> CGPoint {
        let now = look.offset(to: Self.now.moved(by: place).middle)
        return CGPoint(x: now.x - place.x, y: now.y - place.y)
    }

    /// At its limits a map under two fingers did only what was asked last: it never turned, or lost what they had pushed it.
    @Test(arguments: [[0, 1, 2], [0, 2, 1], [1, 0, 2], [1, 2, 0], [2, 0, 1], [2, 1, 0]])
    func atItsLimitsTheMapDoesAllThatTheFingersDoAtOnce(order: [Int]) {
        var wishes = Wishes()
        for next in order {
            switch next {
            case 0: wishes.push(to: Self.pushed, from: Self.now)
            case 1: wishes.zoom(to: 6.1, around: .zero)
            default: wishes.turn(to: 10, around: .zero)
            }
        }
        let all = wishes.look(from: Self.now)
        #expect(all.direction == 10 && all.zoom == 6.1)
        #expect(abs(all.x - Self.pushed.x) < 1e-12 && abs(all.y - Self.pushed.y) < 1e-12)
    }

    @Test func askedAgainItIsTheSameTurnAndTheSameZoomButAnotherPush() {
        var wishes = Wishes()
        for _ in 0..<2 {
            wishes.zoom(to: 6.1, around: CGPoint(x: 30, y: 40))
            wishes.turn(to: 10, around: .zero)
        }
        #expect(wishes.look(from: Self.now).zoom == 6.1 && wishes.look(from: Self.now).direction == 10)
        // MapLibre says how far a finger has come since the last time.
        wishes = Wishes()
        for _ in 0..<2 { wishes.push(to: Self.pushed, from: Self.now) }
        #expect(abs(wishes.look(from: Self.now).x - (2 * Self.pushed.x - Self.now.x)) < 1e-12)
        // The end of a zoom that doesn't go on by itself takes back nothing of a push.
        wishes.zoom(to: Self.now.zoom, around: CGPoint(x: 30, y: 40))
        #expect(abs(wishes.look(from: Self.now).x - (2 * Self.pushed.x - Self.now.x)) < 1e-12)
    }

    /// The trail between the fingers slid away under them: when they turned the map, beside the middle of the screen, and when
    /// they wanted it farther out than it goes.
    @Test(arguments: [-Double.infinity, 5, 5.7, 6]) func thePlaceBetweenTheFingersStaysThere(least: Double) {
        let pivot = CGPoint(x: 90, y: -150)
        for (zoom, direction) in [(4.2, nil), (6.4, nil), (nil, 10), (4.2, 10)] as [(Double?, Double?)] {
            var wishes = Wishes()
            if let zoom { wishes.zoom(to: zoom, around: pivot) }
            if let direction { wishes.turn(to: direction, around: pivot) }
            let look = wishes.look(from: Self.now, least: least)
            #expect(look.zoom == max(zoom ?? 6, least) && look.direction == direction ?? 350)
            let way = Self.moves(pivot, look)
            #expect(hypot(way.x, way.y) < 0.01)
        }
    }

    /// Beyond its limit already, as the sheet has gone down since, the map stays as far out as it is.
    @Test func fartherOutThanItGoesItStaysThere() {
        var wishes = Wishes()
        wishes.zoom(to: 4.2, around: CGPoint(x: 90, y: -150))
        #expect(wishes.look(from: Self.now, least: 7) == Wishes().look(from: Self.now))
        wishes.zoom(to: 6.5, around: .zero)
        #expect(wishes.look(from: Self.now, least: 7).zoom == 6.5)
    }

    /// Two fingers that went along together at a limit left the map behind.
    @Test func atItsLimitsTheMapGoesAlongWithTwoFingers() {
        let pivot = CGPoint(x: 90, y: -150)
        var wishes = Wishes()
        for _ in 0..<2 { wishes.slide(by: CGPoint(x: 20, y: -5)) }
        for _ in 0..<2 {
            let way = Self.moves(pivot, wishes.look(from: Self.now))
            #expect(hypot(way.x - 40, way.y + 10) < 0.01)
            // As far while they zoom it too.
            wishes.zoom(to: 5.5, around: pivot)
        }
    }

    /// It stood still for a moment when the finger went fast along the edge.
    @Test func alongTheEdgeItGoesAsFarAsTheFinger() {
        let edge = Self.kept(50, -85, 8)
        let next = edge.moved(by: CGPoint(x: 70, y: -60)).kept(
            from: edge, seeing: Self.seen, shift: Self.shift, least: 5)
        let way = edge.offset(to: next.middle)
        #expect(abs(way.x - 70) < 0.5 && abs(way.y) < 0.5)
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
