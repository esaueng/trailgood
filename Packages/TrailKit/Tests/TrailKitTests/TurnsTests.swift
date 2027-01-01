import Foundation
import Testing
import WaterKit

@testable import TrailKit

/// Walks along lines with a fix every second, and notes what it is told.
struct TurnWalker {
    struct Told: Equatable {
        var way: Turns.Way
        /// How far it was still, m, straight from where the hiker really was.
        var away: Double
        var place: Coordinate
        var time: Double
    }

    let course: RouteCourse
    let turns: Turns
    var tracker: HikeTracker
    var guide: TurnGuide
    var time = 0.0
    var told: [Told] = []
    /// After each fix.
    var shown: [NextTurn?] = []

    init(_ course: RouteCourse, _ turns: Turns, trails: [[Coordinate]], closed: [[Coordinate]] = []) {
        (self.course, self.turns) = (course, turns)
        tracker = HikeTracker(graph: TrailGraph(lines: trails, closed: closed), startedAt: 0, course: course)
        guide = TurnGuide(turns)
    }

    /// - Parameter trails: All of them, also those of the walk itself.
    init?(
        _ line: [Coordinate], _ kind: RouteCourse.Kind, trails: [[Coordinate]], closed: [[Coordinate]] = []
    ) {
        guard let course = RouteCourse(line, kind: kind) else { return nil }
        let turns = Turns(along: course, among: [testHike(trails)], closed: closed)
        self.init(course, turns, trails: trails, closed: closed)
    }

    mutating func fix(at place: Coordinate, really: Coordinate? = nil, speed: Double, accuracy: Double) {
        _ = tracker.ingest(
            GPSFix(
                t: time, latitude: place.latitude, longitude: place.longitude, horizontalAccuracy: accuracy,
                speed: speed))
        guide.follow(tracker)
        shown.append(guide.next)
        if guide.isDue, let next = guide.next {
            told.append(
                Told(way: next.way, away: next.place.distance(to: really ?? place), place: next.place, time: time))
            guide.tell()
        }
        time += 1
    }

    mutating func walk(_ line: [Coordinate], speed: Double = 1.4, accuracy: Double = 5) {
        let edge = TrailGraph.Edge(line)
        for offset in stride(from: 0, through: edge.length, by: speed) {
            fix(at: edge.point(at: offset), speed: speed, accuracy: accuracy)
        }
    }

    mutating func stand(at place: Coordinate, _ seconds: Int) {
        for i in 0..<seconds {
            let out = 3 * sin(Double(i)) / 111_195
            fix(
                at: Coordinate(latitude: place.latitude + out, longitude: place.longitude), speed: 0, accuracy: 5)
        }
    }

    var ways: [Turns.Way] { told.map(\.way) }
}

private func ways(_ junctions: [Turns.Junction]) -> [Turns.Way] { junctions.compactMap(\.way) }

private func turns(
    _ line: [Coordinate], _ kind: RouteCourse.Kind = .oneWay, trails: [[Coordinate]], closed: [[Coordinate]] = []
) throws -> Turns {
    Turns(along: try #require(RouteCourse(line, kind: kind)), among: [testHike(trails)], closed: closed)
}

/// Comes from the west to (0, 0), and goes on at this many degrees from straight on, to the right.
private func leg(_ degrees: Double, _ length: Double = 400) -> [Coordinate] {
    let angle = degrees * .pi / 180
    return [at(0, 0), at(length * cos(angle), -length * sin(angle))]
}
private let fromWest = [at(-400, 0), at(0, 0)]

private func way(on: Double, others: [Double]) throws -> Turns.Way? {
    let line = fromWest + leg(on).dropFirst()
    let found = try turns(line, trails: [fromWest, leg(on)] + others.map { leg($0) }).forward
    #expect(found.count <= 1)
    return found.first?.way
}

/// A junction, as degrees from straight on: the walk, and the other trails.
struct Fork: Sendable {
    var on: Double
    var others: [Double]
    var way: Turns.Way?
    init(_ on: Double, _ others: [Double], _ way: Turns.Way?) { (self.on, self.others, self.way) = (on, others, way) }

    static let all: [Fork] = [
        Fork(90, [0], .right), Fork(-90, [0], .left), Fork(90, [-90], .right), Fork(-90, [90], .left),
        // A crossing.
        Fork(90, [0, -90], .right), Fork(0, [90, -90], nil), Fork(0, [90], nil), Fork(0, [55], .straight),
        // A fork.
        Fork(-20, [20], .keepLeft), Fork(20, [-20], .keepRight), Fork(0, [35], .keepLeft), Fork(0, [-35], .keepRight),
        Fork(60, [-30], .right), Fork(45, [-45], .keepRight), Fork(45, [-90], .keepRight), Fork(-30, [0], .keepLeft),
        // Too close to each other for a word, or on the same hand.
        Fork(70, [110], .look), Fork(70, [40], .look), Fork(0, [30, -30], .look),
        // One that joins from behind.
        Fork(0, [165], nil),
    ]
}

/// Where the walk can be left, and what it says there.
struct TurnsTests {
    @Test(arguments: Fork.all) func saysWhatAPersonThereSees(_ seen: Fork) throws {
        #expect(try way(on: seen.on, others: seen.others) == seen.way)
    }

    @Test func theOtherWayRoundItIsTheOtherHand() throws {
        let line = fromWest + leg(90).dropFirst()
        let found = try turns(line, trails: [fromWest, leg(90), leg(0)])
        #expect(ways(found.forward) == [.right] && ways(found.backward) == [.left])
        #expect(found.forward[0].from > 395 && found.forward[0].to < 405)
    }

    /// It goes on to the north, next to another trail, and first leaves the junction to the south. "Left" would lead onto that one.
    @Test func aWalkThatFirstGoesToTheOtherSideIsForTheMap() throws {
        func ways(_ first: Coordinate) throws -> [Turns.Way] {
            let line = [at(-400, 0), at(0, 0), first, at(30, 300)]
            return try turns(line, trails: [line, [at(0, 0), at(0, 400)], [at(0, 0), at(0, -400)]]).forward
                .compactMap(\.way)
        }
        #expect(try ways(at(6, -6)) == [.look])
        #expect(try ways(at(6, 6)) == [.left])
        // Less than the lines are out themselves.
        #expect(try ways(at(6, -2)) == [.left])
        // At a fork the way may go a little to the other side, as long as it is the one further over.
        #expect(try way(on: 18, others: [55]) == .keepLeft)
    }

    @Test func aBendOfTheTrailIsNoTurn() throws {
        let line = fromWest + leg(90).dropFirst()
        #expect(try turns(line, trails: [line]).forward.isEmpty)
        // Another trail ends close to it, and doesn't touch it.
        #expect(try turns(line, trails: [line, [at(0, 40), at(0, 400)]]).forward.isEmpty)
    }

    /// Two trails that cross are often drawn with the crossing in pieces.
    @Test func junctionsAFewStepsApartAreOne() throws {
        let line = [at(-400, 0), at(0, 0), at(12, 0), at(12, -400)]
        let found = try turns(line, trails: [line, [at(0, 0), at(0, 400)], [at(12, 0), at(400, 0)]]).forward
        #expect(ways(found) == [.right] && found.count == 1)
    }

    @Test func twoTurnsOnTheSameHandCloseTogetherAreForTheMap() throws {
        let line = [at(-400, 0), at(20, 0), at(20, -400)]
        let found = try turns(line, trails: [line, [at(0, 0), at(0, -400)], [at(20, 0), at(400, 0)]]).forward
        #expect(ways(found) == [.look])
    }

    @Test func aClosedTrailGivesNoDirection() throws {
        let line = fromWest + leg(90).dropFirst()
        let found = try turns(line, trails: [fromWest, leg(90), leg(0)], closed: [leg(0)])
        #expect(ways(found.forward).isEmpty && found.forward.count == 1)
    }

    @Test func turnsAroundAtTheFarEnd() throws {
        let out = [at(0, 0), at(600, 0)]
        let line = out + [at(0, 0)]
        let found = try turns(line, .thereAndBack, trails: [out, [at(300, 0), at(300, 300)]])
        #expect(ways(found.forward) == [.around])
        #expect(found.backward.isEmpty)
        // The trail goes on, or another one begins there.
        #expect(ways(try turns(line, .thereAndBack, trails: [out, [at(600, 0), at(900, 0)]]).forward) == [.around])
        // A side trip on a longer walk.
        let trip = [at(0, 0), at(300, 0), at(300, 200), at(300, 0), at(800, 0)]
        let side = try turns(trip, trails: [[at(0, 0), at(800, 0)], [at(300, 0), at(300, 200)]])
        #expect(ways(side.forward) == [.left, .around, .left])
        #expect(ways(side.backward) == [.right, .around, .right])
    }

    @Test func namesTheTrailThatComesNext() throws {
        func hike(_ name: String, _ line: [Coordinate]) -> Hike {
            var hike = testHike([line])
            hike.name = name
            return hike
        }
        let line = fromWest + leg(90).dropFirst()
        let course = try #require(RouteCourse(line, kind: .oneWay))
        let ridge = hike("Ridge Trail", fromWest + leg(0).dropFirst())
        let shore = hike("Shore Trail", leg(90))
        #expect(Turns(along: course, among: [ridge, shore]).forward.first?.onto == "Shore Trail")
        // Not when it is the same one, or two.
        #expect(Turns(along: course, among: [ridge, hike("All", line), shore]).forward.first?.onto == nil)
    }
}

/// What the hiker is told on the way.
struct TurnGuideTests {
    private let square = [at(0, 0), at(500, 0), at(500, 500), at(0, 500), at(0, 0)]
    /// The square, and a trail straight on at each corner.
    private var trails: [[Coordinate]] {
        [square, [at(500, 0), at(900, 0)], [at(500, 500), at(500, 900)], [at(0, 500), at(-400, 500)]]
    }

    @Test func tellsOnceInTime() throws {
        let line = fromWest + leg(90).dropFirst()
        var walker = try #require(TurnWalker(line, .oneWay, trails: [fromWest, leg(90), leg(0)]))
        walker.walk(line)
        #expect(walker.ways == [.right])
        #expect((25...60).contains(walker.told[0].away))
        // On the screen from the start until it is taken.
        #expect(walker.shown[20]?.way == .right && walker.shown.last! == nil)
        let after = Int((400 + 25) / 1.4)
        #expect(walker.shown[after] == nil)
    }

    @Test func bothWaysRoundALoop() throws {
        var walker = try #require(TurnWalker(square, .loop, trails: trails))
        walker.walk(square)
        #expect(walker.ways == [.left, .left, .left])
        walker = try #require(TurnWalker(square, .loop, trails: trails))
        walker.walk(square.reversed())
        #expect(walker.ways == [.right, .right, .right])
    }

    /// Two bends of the walk are so close together that nobody knows on which the hiker is. Both lead to the same turn.
    @Test func onAWindingWalk() throws {
        let line = [
            at(0, 0), at(60, 0), at(66, 6), at(60, 12), at(30, 12), at(24, 18), at(30, 24), at(130, 24), at(130, 200),
        ]
        var walker = try #require(TurnWalker(line, .oneWay, trails: [line, [at(130, 24), at(400, 24)]]))
        walker.walk(line)
        #expect(walker.ways == [.left])
        // Where the way back and forth lies side by side, too.
        #expect(
            walker.shown.count { $0?.way == .left } > 100, "\(walker.shown.map { $0.map { Int($0.distance) } ?? -1 })")
    }

    @Test func begunInTheMiddle() throws {
        var walker = try #require(TurnWalker(square, .loop, trails: trails))
        walker.walk([at(500, 250), at(500, 500), at(0, 500), at(0, 0), at(500, 0), at(500, 250)])
        #expect(walker.ways == [.left, .left, .left])
        walker = try #require(TurnWalker(square, .loop, trails: trails))
        walker.walk([at(500, 250), at(500, 0), at(0, 0), at(0, 500), at(500, 500), at(500, 250)])
        #expect(walker.ways == [.right, .right, .right])
    }

    @Test func saysNothingBeforeItKnowsTheDirection() throws {
        var walker = try #require(TurnWalker(square, .loop, trails: trails))
        walker.stand(at: at(500, 250), 60)
        #expect(walker.shown.allSatisfy { $0 == nil })
    }

    @Test func thereAndBackHasTheOtherHand() throws {
        let line = [at(0, 0), at(300, 0), at(300, 300), at(300, 0), at(0, 0)]
        let trails = [[at(0, 0), at(700, 0)], [at(300, 0), at(300, 300)]]
        var walker = try #require(TurnWalker(line, .thereAndBack, trails: trails))
        walker.walk(line)
        #expect(walker.ways == [.left, .around, .right])
    }

    /// A loop at the end of a trail can be walked either way round, and nobody knows which way it will be.
    @Test func whereTheWayToALoopMeetsIt() throws {
        let loop = [at(400, 0), at(700, -300), at(1000, 0), at(700, 300), at(400, 0)]
        let line = [at(0, 0)] + loop + [at(0, 0)]
        var walker = try #require(TurnWalker(line, .loop, trails: [[at(0, 0), at(400, 0)], loop]))
        walker.walk(line)
        // Back at the way in it is clear.
        #expect(walker.ways == [.look, .keepRight])
    }

    @Test func aFigureOfEight() throws {
        // Two loops that meet in one place, where it comes by twice.
        let line = [
            at(0, 0), at(300, 0), at(300, 300), at(0, 300), at(0, 0), at(-300, 0), at(-300, -300), at(0, -300),
            at(0, 0),
        ]
        var walker = try #require(TurnWalker(line, .loop, trails: [line]))
        walker.walk(line)
        // In the middle it comes from the north and turns right, to the west.
        #expect(walker.ways == [.right])
        let half = [at(150, 0), at(300, 0), at(300, 300), at(0, 300), at(0, 0), at(-300, 0), at(-300, -300)]
        walker = try #require(TurnWalker(line, .loop, trails: [line]))
        walker.walk(half + [at(0, -300), at(0, 0), at(150, 0)])
        #expect(walker.ways == [.right, .right])
    }

    @Test func aPlaceThatComesTwice() throws {
        // To the right at a crossing, and to the right again when it comes back there from another side.
        let line = [at(-400, 0), at(0, 0), at(0, -300), at(300, -300), at(300, 0), at(0, 0), at(0, 400)]
        var walker = try #require(TurnWalker(line, .oneWay, trails: [line]))
        walker.walk(line)
        #expect(walker.ways == [.right, .right])
        #expect(walker.told.allSatisfy { $0.place.distance(to: at(0, 0)) < 5 })
    }

    @Test func aStopAtTheJunction() throws {
        let line = fromWest + leg(90).dropFirst()
        var walker = try #require(TurnWalker(line, .oneWay, trails: [fromWest, leg(90), leg(0)]))
        walker.walk([at(-400, 0), at(-2, 0)])
        walker.stand(at: at(-2, 0), 300)
        #expect(walker.shown.last??.way == .right)
        walker.walk([at(-2, 0), at(0, 0), at(0, -400)])
        #expect(walker.ways == [.right] && walker.shown.last! == nil)
    }

    @Test func aMissedTurnIsNotToldAgain() throws {
        let line = fromWest + leg(90).dropFirst()
        var walker = try #require(TurnWalker(line, .oneWay, trails: [fromWest, leg(90), leg(0)]))
        walker.walk([at(-400, 0), at(200, 0)])
        #expect(walker.ways == [.right] && walker.shown.last! == nil)
        guard case .off = walker.tracker.onRoute else {
            Issue.record("Not off the route")
            return
        }
        // Back to it: the walk goes on to the left from here.
        walker.walk([at(200, 0), at(0, 0), at(0, -400)])
        #expect(!walker.ways.dropFirst().contains(.right))
    }

    @Test func poorGPSGivesNoDirection() throws {
        let line = fromWest + leg(90).dropFirst()
        var walker = try #require(TurnWalker(line, .oneWay, trails: [fromWest, leg(90), leg(0)]))
        walker.walk(line, accuracy: 45)
        #expect(walker.told.isEmpty && walker.shown.allSatisfy { $0 == nil })
    }

    @Test func aGapInGPSOverATurn() throws {
        var walker = try #require(TurnWalker(square, .loop, trails: trails))
        walker.walk([at(0, 0), at(400, 0)])
        walker.time += 200
        walker.walk([at(500, 150), at(500, 500), at(0, 500)])
        #expect(walker.ways == [.left, .left])
        #expect(walker.told.allSatisfy { $0.place.distance(to: at(500, 0)) > 100 })
    }

    @Test func anOwnWayAwayFromTheTrails() throws {
        // A stretch without a trail between two of them. Nothing says it could be left there but the trails at its ends.
        let line = [at(0, 0), at(400, 0), at(400, -200), at(800, -200)]
        let trails = [[at(0, 0), at(700, 0)], [at(100, -200), at(800, -200)]]
        var walker = try #require(TurnWalker(line, .oneWay, trails: trails + [[at(400, 0), at(400, -200)]]))
        walker.walk(line)
        #expect(walker.ways == [.right, .left])
        #expect(ways(try turns(line, trails: trails).forward) == [.right, .left])
    }

    @Test func nothingNearAClosedPart() throws {
        let line = fromWest + leg(90).dropFirst()
        var walker = try #require(
            TurnWalker(line, .oneWay, trails: [fromWest, leg(90), leg(0)], closed: [[at(20, 0), at(400, 0)]]))
        walker.walk(line)
        #expect(walker.told.isEmpty && walker.shown.allSatisfy { $0 == nil })
    }

    /// It is worked out on the side, and may not change what the tracker makes of the same fixes.
    @Test func theTrackerDoesNotNotice() throws {
        let course = try #require(RouteCourse(square, kind: .loop))
        var walker = try #require(TurnWalker(square, .loop, trails: trails))
        walker.walk(square)
        var alone = HikeTracker(graph: TrailGraph(lines: trails), startedAt: 0, course: course)
        let edge = TrailGraph.Edge(square)
        for (i, offset) in stride(from: 0, through: edge.length, by: 1.4).enumerated() {
            let place = edge.point(at: offset)
            _ = alone.ingest(
                GPSFix(
                    t: Double(i), latitude: place.latitude, longitude: place.longitude, horizontalAccuracy: 5,
                    speed: 1.4))
        }
        #expect(alone.distance == walker.tracker.distance && alone.path == walker.tracker.path)
    }
}
