import Testing

@testable import TrailKit

struct TrailGraphTests {
    @Test func findsTheNearestPointOnALongSegment() throws {
        let graph = TrailGraph(lines: [[at(0, 0), at(1000, 0)]])
        let near = try #require(graph.nearest(to: at(400, 30)))
        #expect(abs(near.distance - 30) < 0.1)
        #expect(near.coordinate.distance(to: at(400, 0)) < 0.5)
    }

    @Test func measuresTheShorterWayRoundALoop() throws {
        let graph = TrailGraph(lines: [[at(0, 0), at(100, 0), at(100, 100), at(0, 100), at(0, 0)]])
        let start = graph.origin(at: try #require(graph.nearest(to: at(0, 10))))
        let there = try #require(graph.nearest(to: at(50, 0)))
        #expect(abs(try #require(graph.distance(from: start, to: there)) - 60) < 0.5)
    }

    @Test func joinsALineThatEndsBesideAnother() throws {
        // The side trail stops 6 m short of the middle of the main trail.
        let graph = TrailGraph(lines: [[at(0, 0), at(1000, 0)], [at(500, 6), at(500, 300)]])
        let start = graph.origin(at: try #require(graph.nearest(to: at(200, 0))))
        let there = try #require(graph.nearest(to: at(500, 206)))
        #expect(abs(try #require(graph.distance(from: start, to: there)) - 500) < 1)
        #expect(graph.edges.count == 3)
        #expect(abs(graph.length - 1294) < 1)
    }

    /// One line that goes out 300 m and round a loop, ending 4 m from its own side. Drawn both ways round.
    @Test(arguments: [false, true]) func joinsALineThatEndsBesideItself(reversed: Bool) throws {
        let line = [at(0, 0), at(300, 0), at(500, 0), at(500, 200), at(300, 200), at(300, 4)]
        let graph = TrailGraph(lines: [reversed ? line.reversed() : line])
        #expect(graph.edges.count == 2)
        // Back along the last side of the loop, not all the way round it.
        #expect(abs(try #require(try way(graph, at(0, 0), at(300, 100))) - 396) < 1)
        #expect(abs(graph.length - 1096) < 1)
    }

    @Test func aBendAtTheEndOfALineIsNotALoop() throws {
        let graph = TrailGraph(lines: [[at(0, 0), at(300, 0), at(300, 6), at(285, 6)]])
        #expect(graph.edges.count == 1)
        // A loop that already meets itself needs no junction.
        #expect(TrailGraph(lines: [[at(0, 0), at(300, 0), at(300, 300), at(0, 0)]]).edges.count == 1)
    }

    @Test func hasNoWayBetweenSeparatePieces() throws {
        let graph = TrailGraph(lines: [[at(0, 0), at(100, 0)], [at(150, 0), at(250, 0)]])
        let start = graph.origin(at: try #require(graph.nearest(to: at(0, 0))))
        #expect(graph.distance(from: start, to: try #require(graph.nearest(to: at(200, 0)))) == nil)
    }

    private func way(_ graph: TrailGraph, _ from: Coordinate, _ to: Coordinate) throws -> Double? {
        let start = graph.origin(at: try #require(graph.nearest(to: from)))
        return graph.distance(from: start, to: try #require(graph.nearest(to: to)))
    }

    @Test func goesRoundAClosedStretch() throws {
        let loop = [[at(0, 0), at(100, 0), at(100, 100), at(0, 100), at(0, 0)]]
        let open = TrailGraph(lines: loop)
        #expect(abs(try #require(try way(open, at(10, 0), at(90, 0))) - 80) < 0.5)
        let shut = TrailGraph(lines: loop, closed: [[at(40, 0), at(60, 0)]])
        #expect(abs(try #require(try way(shut, at(10, 0), at(90, 0))) - 320) < 0.5)
        #expect(try way(shut, at(10, 0), at(50, 0)) == nil)
        #expect(abs(shut.length - open.length) < 0.5)
        #expect(abs(shut.edges.filter(\.isClosed).reduce(0) { $0 + $1.length } - 20) < 0.5)
    }

    @Test(arguments: [6.0, 9, 30]) func noWayLeadsOverAClosedBridge(length: Double) throws {
        // Both as one line with a closed stretch in it, and as three lines.
        let ends = [at(0, 0), at(100, 0), at(100 + length, 0), at(300, 0)]
        for lines in [[ends], zip(ends, ends.dropFirst()).map { [$0, $1] }] {
            let graph = TrailGraph(lines: lines, closed: [[ends[1], ends[2]]])
            #expect(try way(graph, at(10, 0), at(200, 0)) == nil)
            #expect(abs(try #require(try way(graph, at(150, 0), at(200, 0))) - 50) < 0.5)
        }
    }

    @Test func noWayLeadsOverAClosedBridgeWithATrailAtItsMiddle() throws {
        let ends = [at(0, 0), at(100, 0), at(103, 0), at(106, 0), at(300, 0)]
        // The side trail ends on the bridge, and then 3 m beside it, within reach of both of its ends.
        for side in [at(103, 0), at(103, 3)] {
            let lines = zip(ends, ends.dropFirst()).map { [$0, $1] } + [[side, at(103, 200)]]
            let graph = TrailGraph(lines: lines, closed: [[ends[1], ends[2], ends[3]]])
            #expect(try way(graph, at(10, 0), at(200, 0)) == nil)
        }
    }

    @Test func onlyAHikeThatIsAllClosedKeepsItsWays() throws {
        var hike = testHike()
        hike.access.status = .closed
        hike.access.isPlaced = true
        hike.sections = [Hike.Section(kind: .closed, lines: [[at(0, 0), at(1000, 0)]])]
        #expect(try way(TrailGraph(hike: hike), at(10, 0), at(990, 0)) != nil)
        #expect(!hike.hasUnplacedClosure)
        // Partly closed, but it is not clear which part, so all of it is marked.
        hike.access.status = .partlyClosed
        #expect(try way(TrailGraph(hike: hike), at(10, 0), at(990, 0)) == nil)
        hike.access.status = .closed
        // The agency lists 960 m of it, which TrailGood Data also calls closed.
        hike.sections = [Hike.Section(kind: .closed, lines: [[at(20, 0), at(980, 0)]])]
        #expect(try way(TrailGraph(hike: hike), at(10, 0), at(990, 0)) == nil)
        // Even less than a metre of open trail.
        hike.lines.append([at(1100, 0), at(1100.8, 0)])
        hike.sections = [Hike.Section(kind: .closed, lines: [[at(0, 0), at(1000, 0)]])]
        #expect(try way(TrailGraph(hike: hike), at(10, 0), at(990, 0)) == nil)
        hike.access.isPlaced = false
        #expect(hike.hasUnplacedClosure)
    }

    @Test func trailsThatMeetAtAClosedStretchStayOpen() throws {
        let cross = [[at(0, 0), at(100, 0)], [at(100, 0), at(200, 0)], [at(100, 0), at(100, 300)]]
        let graph = TrailGraph(lines: cross, closed: [cross[2]])
        #expect(abs(try #require(try way(graph, at(10, 0), at(190, 0))) - 180) < 0.5)
        #expect(graph.edges.filter(\.isClosed).count == 1)
    }

    @Test func theWayGoesOnPastAClosedTrailAcross() throws {
        // As one line, and as one on each side.
        for closed in [[[at(100, -200), at(100, 200)]], [[at(100, -200), at(100, 0)], [at(100, 0), at(100, 200)]]] {
            let graph = TrailGraph(
                lines: [[at(0, 0), at(100, 0)], [at(100, 0), at(200, 0)]] + closed, closed: closed)
            #expect(abs(try #require(try way(graph, at(10, 0), at(190, 0))) - 180) < 0.5)
            #expect(try way(graph, at(10, 0), at(100, 50)) == nil)
            // The arrow stays straight on, all the way over the junction.
            let start = graph.origin(at: try #require(graph.nearest(to: at(190, 0), closed: false)))
            for x in 60...130 {
                let here = try #require(graph.nearest(to: at(Double(x), 0), closed: false))
                let heading = try #require(graph.way(from: here, backTo: start)?.heading, "\(x) m")
                #expect(abs(heading - 90) < 1)
            }
        }
    }

    /// Such as at the fences of a railway without a crossing.
    @Test(arguments: [3.0, 8]) func noWayLeadsAcrossAClosedTrailThatOthersOnlyComeNear(gap: Double) throws {
        let (west, east) = ([at(0, 0), at(100 - gap / 2, 0)], [at(100 + gap / 2, 0), at(200, 0)])
        for closed in [[[at(100, -200), at(100, 200)]], [[at(100, -200), at(100, 0)], [at(100, 0), at(100, 200)]]] {
            let graph = TrailGraph(lines: [west, east] + closed, closed: closed)
            #expect(try way(graph, at(10, 0), at(190, 0)) == nil)
        }
        // Without a closed trail in between, such a gap is a junction.
        #expect(try way(TrailGraph(lines: [west, east]), at(10, 0), at(190, 0)) != nil)
    }

    @Test func hasNoDirectionRightBesideAClosedTrail() throws {
        let open = [at(-100, 0), at(0, 0), at(0, 1.2), at(18, 1.2), at(18, 51.2)]
        let closed = [at(0, 0), at(300, 0)]
        let graph = TrailGraph(lines: [open, closed], closed: [closed])
        let start = graph.origin(at: try #require(graph.nearest(to: at(18, 50), closed: false)))
        let here = try #require(graph.nearest(to: at(0, 0), closed: false))
        let way = try #require(graph.way(from: here, backTo: start))
        #expect(way.heading == nil && way.line.count >= 4)
    }

    @Test func theWaySetsOffAlongTheOpenTrailAtAFork() throws {
        // The closed trail runs east. The open one goes a little north first, and has its next bend far to the east.
        for north in [5.0, 6, 7, 8, 10, 15, 30] {
            let open = [at(-100, 0), at(0, 0), at(0, north), at(300, north)]
            let closed = [at(0, 0), at(300, 0)]
            let graph = TrailGraph(lines: [open, closed], closed: [closed])
            let start = graph.origin(at: try #require(graph.nearest(to: at(290, north), closed: false)))
            let here = try #require(graph.nearest(to: at(0, 0), closed: false))
            let heading = try #require(graph.way(from: here, backTo: start)?.heading)
            // Seen by someone facing the closed trail, that is to the left and not straight on.
            #expect(heading >= 0 && heading < 90 - 22.5, "\(heading)")
        }
    }

    @Test func aHikeWithoutLinesHasNoNearestPoint() {
        #expect(TrailGraph(lines: []).nearest(to: at(0, 0)) == nil)
    }

    @Test func drawsTheWayBackAsLongAsItSays() throws {
        // A loop with a trail across it, and one that leads there.
        let graph = TrailGraph(lines: [
            [at(-200, 0), at(0, 0)], [at(0, 0), at(300, 0), at(300, 300), at(0, 300), at(0, 0)],
            [at(150, 4), at(150, 296)],
        ])
        for (from, to) in [
            (at(-150, 0), at(300, 200)), (at(150, 100), at(150, 200)), (at(150, 200), at(150, 100)),
            (at(0, 100), at(10, 0)), (at(290, 300), at(-10, 0)), (at(0, 0), at(300, 300)),
        ] {
            let origin = graph.origin(at: try #require(graph.nearest(to: from)))
            let there = try #require(graph.nearest(to: to))
            let way = try #require(graph.way(from: there, backTo: origin))
            #expect(way.length == graph.distance(from: origin, to: there))
            #expect(way.line.first?.distance(to: to) ?? 100 < 1 && way.line.last?.distance(to: from) ?? 100 < 1)
            // The gaps closed at junctions add no length.
            let drawn = zip(way.line, way.line.dropFirst()).reduce(0) { $0 + $1.0.distance(to: $1.1) }
            #expect(abs(drawn - way.length) <= 9)
            #expect(way.line.allSatisfy { graph.nearest(to: $0)?.distance ?? 100 < 1 })
        }
    }

    @Test func theWayBackKeepsClearOfAClosedPart() throws {
        let loop = [at(0, 0), at(300, 0), at(300, 300), at(0, 300), at(0, 0)]
        let graph = TrailGraph(lines: [loop], closed: [[at(100, 0), at(200, 0)]])
        let origin = graph.origin(at: try #require(graph.nearest(to: at(50, 0))))
        let there = try #require(graph.nearest(to: at(250, 0)))
        let way = try #require(graph.way(from: there, backTo: origin))
        #expect(abs(way.length - 1000) < 1)
        #expect(abs(try #require(way.heading) - 90) < 1)
        #expect(!way.line.contains { $0.distance(to: at(150, 0)) < 49 })
        let shut = TrailGraph(lines: [[at(0, 0), at(300, 0)]], closed: [[at(100, 0), at(200, 0)]])
        let start = shut.origin(at: try #require(shut.nearest(to: at(0, 0))))
        #expect(shut.way(from: try #require(shut.nearest(to: at(300, 0))), backTo: start) == nil)
    }

    /// Where the hiker is on a trail that runs east, which way they go, and how far it is to the closed part from 500 m.
    @Test(arguments: [
        (450.0, 90.0, 50.0), (450, 40, 50), (450, 270, nil), (450, 0, nil), (300, 90, nil), (700, 270, 50),
        (700, 90, nil), (560, 90, nil),
    ] as [(Double, Double, Double?)])
    func warnsOfAClosedPartOnlyOnTheWay(place: Double, heading: Double, expected: Double?) throws {
        // In three lines, as most trails are.
        let lines = [[at(0, 0), at(480, 0)], [at(480, 0), at(650, 0)], [at(650, 0), at(1000, 0)]]
        let graph = TrailGraph(lines: lines, closed: [[at(500, 0), at(650, 0)]])
        let ahead = graph.closedAhead(of: try #require(graph.nearest(to: at(place, 0))), heading: heading, within: 100)
        #expect((ahead == nil) == (expected == nil))
        #expect(abs((ahead ?? 0) - (expected ?? 0)) < 1)
    }

    @Test func anOpenTrailToTurnOffToIsNoReasonToTurnAround() throws {
        let lines = [[at(0, 0), at(1000, 0)], [at(480, 0), at(480, 300)]]
        let graph = TrailGraph(lines: lines, closed: [[at(500, 0), at(650, 0)]])
        #expect(graph.closedAhead(of: try #require(graph.nearest(to: at(450, 0))), heading: 90, within: 100) == nil)
        #expect(graph.closedAhead(of: try #require(graph.nearest(to: at(490, 0))), heading: 90, within: 100) != nil)
    }

    @Test(arguments: [(0.0, 90.0, 90.0), (90, 0, -90), (350, 10, 20), (10, 350, -20), (0, 180, 180), (180, 0, 180)])
    func turnsTheShorterWay(from: Double, to: Double, turn: Double) {
        #expect(TrailGraph.turn(from: from, to: to) == turn)
    }
}
