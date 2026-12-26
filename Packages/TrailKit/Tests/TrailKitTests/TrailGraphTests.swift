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

    @Test func hasNoWayBetweenSeparatePieces() throws {
        let graph = TrailGraph(lines: [[at(0, 0), at(100, 0)], [at(150, 0), at(250, 0)]])
        let start = graph.origin(at: try #require(graph.nearest(to: at(0, 0))))
        #expect(graph.distance(from: start, to: try #require(graph.nearest(to: at(200, 0)))) == nil)
    }

    @Test func aHikeWithoutLinesHasNoNearestPoint() {
        #expect(TrailGraph(lines: []).nearest(to: at(0, 0)) == nil)
    }
}
