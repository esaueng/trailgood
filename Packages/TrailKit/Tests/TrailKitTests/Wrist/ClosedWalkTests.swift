import Foundation
import Testing
import WaterKit

@testable import TrailKit

struct ClosedWalkTests {
    private static let trail = [at(0, 0), at(2000, 0)]
    private static let round = [at(0, 0), at(500, 0), at(500, 500), at(0, 500), at(0, 0)]

    private func hike(
        _ line: [Coordinate], _ shape: Hike.Shape, closed: [Coordinate]?, status: Hike.Access.Status = .partlyClosed,
        isPlaced: Bool = true
    ) -> Hike {
        var hike = testHike([line])
        hike.shape = shape
        hike.walkMiles = TrailGraph.Edge(line).length / 1609.344
        hike.access = Hike.Access(status: status, closedMiles: 0.1, notes: [], season: [], isPlaced: isPlaced)
        hike.sections = closed.map { [Hike.Section(kind: .closed, lines: [$0])] } ?? []
        return hike
    }

    private func walk(_ walk: inout ClosedWalk, _ line: [Coordinate], from start: Double = 0) {
        let edge = TrailGraph.Edge(line)
        for (i, offset) in stride(from: 0, through: edge.length, by: 1.4).enumerated() {
            let place = edge.point(at: offset)
            walk.ingest(
                GPSFix(
                    t: start + Double(i), latitude: place.latitude, longitude: place.longitude, horizontalAccuracy: 5,
                    speed: 1.4))
        }
    }

    private func isNear(_ a: Double?, _ b: Double, within limit: Double = 0.01) -> Bool {
        a.map { abs($0 - b) <= limit } ?? false
    }

    /// There and back it is passed twice.
    @Test func aTrailThereAndBack() throws {
        let hike = hike(Self.trail, .oneWay, closed: [at(1200, 0), at(1400, 0)])
        #expect(hike.course == nil)
        var closed = try #require(ClosedWalk(hike))
        #expect(closed.line.here == nil && closed.closedAhead == nil && closed.line.closed.count == 2)
        #expect(isNear(closed.line.closed[0].lowerBound, 0.3) && isNear(closed.line.closed[0].upperBound, 0.35))
        #expect(isNear(closed.line.closed[1].lowerBound, 0.65) && isNear(closed.line.closed[1].upperBound, 0.7))
        walk(&closed, [at(0, 0), at(400, 0)])
        #expect(isNear(closed.line.here, 0.1) && isNear(closed.closedAhead, 800, within: 25))
        // It turns around before it.
        walk(&closed, [at(400, 0), at(1000, 0), at(700, 0)], from: 300)
        #expect(isNear(closed.line.here, 1 - 700.0 / 4000) && closed.closedAhead == nil)
    }

    @Test(arguments: [false, true]) func aLoopEitherWayRound(isBackwards: Bool) throws {
        let hike = hike(Self.round, .loop, closed: [at(500, 100), at(500, 200)])
        var closed = try #require(ClosedWalk(hike))
        #expect(closed.line.closed.count == 1 && isNear(closed.line.closed[0].lowerBound, 0.3))
        let way = isBackwards ? Self.round.reversed() : Self.round
        walk(&closed, TrailGraph.Edge(way).part(from: 0, to: 300))
        #expect(isNear(closed.line.here, 0.15, within: 0.02))
        #expect(isNear(closed.line.closed[0].lowerBound, isBackwards ? 0.65 : 0.3, within: 0.02))
        #expect(isNear(closed.closedAhead, isBackwards ? 1000 : 300, within: 30))
    }

    /// Begun half way round, the ring begins there too.
    @Test func aLoopBegunInTheMiddle() throws {
        var closed = try #require(ClosedWalk(hike(Self.round, .loop, closed: [at(100, 0), at(200, 0)])))
        walk(&closed, [at(500, 500), at(100, 500)])
        #expect(isNear(closed.line.here, 0.2, within: 0.02) && closed.line.closed.count == 1)
        #expect(isNear(closed.line.closed.first?.lowerBound, 0.55, within: 0.02))
        #expect(isNear(closed.closedAhead, 700, within: 30))
    }

    /// Off the trail nobody knows where on it the hiker is, but the closed part stays.
    @Test func offTheTrail() throws {
        var closed = try #require(ClosedWalk(hike(Self.trail, .oneWay, closed: [at(1200, 0), at(1400, 0)])))
        walk(&closed, [at(0, 0), at(400, 0)])
        walk(&closed, [at(400, 20), at(400, 300)], from: 300)
        #expect(closed.line.here == nil && !closed.line.closed.isEmpty)
    }

    /// Only where the data says what is closed and where, and there is one way to walk it.
    @Test func hikesWithoutOne() {
        let part = [at(1200, 0), at(1400, 0)]
        #expect(ClosedWalk(hike(Self.trail, .oneWay, closed: nil, status: .noClosureListed)) == nil)
        #expect(ClosedWalk(hike(Self.trail, .oneWay, closed: part, isPlaced: false)) == nil)
        #expect(ClosedWalk(hike(Self.trail, .oneWay, closed: Self.trail, status: .closed)) == nil)
        #expect(ClosedWalk(hike(Self.trail, .network, closed: part)) == nil)
        #expect(ClosedWalk(hike(Self.trail, .oneWay, closed: part, status: .rerouted)) != nil)
    }

    @Test func itsHeights() throws {
        var hike = hike(Self.trail, .oneWay, closed: [at(1200, 0), at(1400, 0)])
        #expect(ClosedWalk(hike)?.profile == nil)
        hike.heights = TrailHeights(lines: hike.lines, text: heightText([[200, 210, 220, 230, 240]]))
        let profile = try #require(ClosedWalk(hike)?.profile)
        #expect(isNear(profile.length, 4000, within: 10) && isNear(profile.highest.distance, 2000, within: 30))
    }
}

struct HillShapeTests {
    @Test func aHill() throws {
        let profile = try #require(ElevationProfile(heights: [100, 150, 200, 150, 120], length: 400))
        let hill = HillShape(profile)
        #expect(hill.points.map(\.along) == [0, 0.25, 0.5, 0.75, 1])
        #expect(hill.points.map(\.height) == [0, 0.5, 1, 0.5, 0.2])
        #expect(hill.height(at: 0.125) == 0.25 && hill.height(at: 0) == 0 && hill.height(at: 1) == 0.2)
        let part = hill.part(from: 0.125, to: 0.5)
        #expect(part.map(\.along) == [0.125, 0.25, 0.5] && part.map(\.height) == [0.25, 0.5, 1])
        #expect(hill.part(from: 0.5, to: 0.5).isEmpty)
    }

    /// Ten feet up are no mountain.
    @Test func aFlatWalkLooksFlat() throws {
        let hill = HillShape(try #require(ElevationProfile(heights: [100, 103, 100], length: 400)))
        #expect(hill.points.map(\.height).max().map { $0 <= 0.11 } == true)
        let level = HillShape(try #require(ElevationProfile(heights: [100, 100], length: 400)))
        #expect(level.points.allSatisfy { $0.height == 0 })
    }

    @Test func aLongWalkHasFewPoints() throws {
        let heights = (0..<3000).map { Float(200 + 40 * sin(Double($0) / 50)) }
        let hill = HillShape(try #require(ElevationProfile(heights: heights, length: 60_000)))
        #expect(hill.points.count <= 90 && hill.points.last?.along == 1)
    }
}
