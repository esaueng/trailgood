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
        #expect(!hike.givesDirections)
        hike.access.isPlaced = false
        #expect(hike.hasUnplacedClosure)
    }

    @Test func trailsThatMeetAtAClosedStretchStayOpen() throws {
        let cross = [[at(0, 0), at(100, 0)], [at(100, 0), at(200, 0)], [at(100, 0), at(100, 300)]]
        let graph = TrailGraph(lines: cross, closed: [cross[2]])
        #expect(abs(try #require(try way(graph, at(10, 0), at(190, 0))) - 180) < 0.5)
        #expect(graph.edges.filter(\.isClosed).count == 1)
    }

    @Test func aHikeWithoutLinesHasNoNearestPoint() {
        #expect(TrailGraph(lines: []).nearest(to: at(0, 0)) == nil)
    }
}
