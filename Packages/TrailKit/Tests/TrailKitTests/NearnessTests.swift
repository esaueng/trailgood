import Foundation
import Testing

@testable import TrailKit

/// What makes the trails quick to join must not change them.
struct NearnessTests {
    private struct Dice: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return state ^ (state >> 29)
        }
    }

    /// A line that wanders about and crosses itself.
    private static func line(_ count: Int, _ dice: inout Dice) -> [Coordinate] {
        var (east, north) = (0.0, 0.0)
        return (0..<count).map { _ in
            east += .random(in: -30...40, using: &dice)
            north += .random(in: -30...30, using: &dice)
            return at(east, north)
        }
    }

    /// The nearest place on a line, the slow way: each of its straight pieces by itself, the first of two just as near.
    private static func nearest(to place: Coordinate, on edge: TrailGraph.Edge) -> (distance: Double, offset: Double) {
        var best = (distance: Double.infinity, offset: 0.0)
        for i in 1..<edge.points.count {
            let piece = TrailGraph.Edge([edge.points[i - 1], edge.points[i]])
            guard let near = piece.nearest(to: place), near.distance < best.distance else { continue }
            let share = piece.length > 0 ? near.offset / piece.length : 0
            best = (near.distance, edge.along[i - 1] + share * (edge.along[i] - edge.along[i - 1]))
        }
        return best
    }

    @Test(arguments: [2, 32, 33, 34, 49, 500]) func theNearestPlaceOnALongLineIsTheSame(count: Int) throws {
        var dice = Dice(state: UInt64(count))
        let edge = TrailGraph.Edge(Self.line(count, &dice))
        for _ in 0..<300 {
            let place = at(.random(in: -500...3000, using: &dice), .random(in: -800...800, using: &dice))
            let want = Self.nearest(to: place, on: edge)
            let near = try #require(edge.nearest(to: place))
            #expect(near.distance == want.distance)
            #expect(abs(near.offset - want.offset) < 1e-6)
            for limit in [1.0, 10, want.distance, want.distance.nextDown] {
                let found = edge.nearest(to: place, within: limit)
                #expect(found?.distance == (want.distance <= limit ? want.distance : nil))
            }
            let offset = Double.random(in: -10...edge.length + 10, using: &dice)
            let next = edge.along.firstIndex { $0 >= offset } ?? edge.points.count - 1
            #expect(edge.point(at: offset).distance(to: edge.points[next]) <= max(0, edge.along[next] - offset) + 0.01)
            // Only between two places along it.
            let part = edge.length * 0.4...edge.length * 0.6
            let inside = try #require(edge.nearest(to: place, in: part))
            #expect(inside.offset >= part.lowerBound - 1e-6 && inside.offset <= part.upperBound + 1e-6)
            #expect(inside.distance >= near.distance)
            let steps = stride(from: part.lowerBound, through: part.upperBound, by: max(0.5, edge.length / 2000))
            let sampled = steps.map { edge.point(at: $0).distance(to: place) }.min() ?? .infinity
            #expect(inside.distance <= sampled + 0.5)
        }
    }

    @Test func noAreaThatIsNearIsLeftOut() {
        var dice = Dice(state: 7)
        let areas = (0..<400).map { _ -> Bounds in
            let (east, north) = (
                Double.random(in: -5000...5000, using: &dice), Double.random(in: -5000...5000, using: &dice)
            )
            let size = Double.random(in: 0...3000, using: &dice) * Double.random(in: 0...1, using: &dice)
            return Bounds([at(east, north), at(east + size, north + size / 2)])
        }
        let index = AreaIndex(areas)
        for area in areas {
            let near = index.near(area)
            #expect(near == near.sorted() && Set(near).count == near.count)
            let want = areas.indices.filter { areas[$0].meets(area, margin: 40) }
            #expect(Set(want).isSubset(of: near))
        }
    }
}
