import Foundation
import Testing

@testable import TrailKit

struct WalkRingTests {
    private func names(_ pieces: [WalkLine.Piece]) -> [String] { pieces.map { "\($0.kind)" } }

    /// Every place on the ring has one color, whatever is closed where.
    private func isWhole(_ pieces: [WalkLine.Piece]) -> Bool {
        pieces.first?.from == 0 && pieces.last?.to == 1
            && zip(pieces, pieces.dropFirst()).allSatisfy { $0.to == $1.from }
    }

    @Test func whatIsBehindAndAhead() {
        #expect(
            WalkLine(here: 0.4).pieces() == [
                .init(.walked, from: 0, to: 0.4), .init(.ahead, from: 0.4, to: 1),
            ])
        #expect(WalkLine(here: 0).pieces() == [.init(.ahead, from: 0, to: 1)])
        #expect(WalkLine(here: 1).pieces() == [.init(.walked, from: 0, to: 1)])
        // Nobody knows yet where the hiker is, so nothing is behind them.
        #expect(WalkLine().pieces() == [.init(.ahead, from: 0, to: 1)])
        #expect(WalkLine(here: 1.2).here == 1)
    }

    @Test func aClosedPartIsWhereItIs() {
        let line = WalkLine(here: 0.2, closed: [0.6...0.7])
        let pieces = line.pieces()
        #expect(names(pieces) == ["walked", "ahead", "closed", "ahead"] && isWhole(pieces))
        #expect(pieces[2].from == 0.6 && pieces[2].to == 0.7)
        #expect(line.nextClosed.map { abs($0 - 0.4) < 1e-9 } == true)
        #expect(names(WalkLine(here: 0.65, closed: [0.6...0.7]).pieces()) == ["walked", "closed", "ahead"])
        #expect(WalkLine(here: 0.65, closed: [0.6...0.7]).nextClosed == 0)
        #expect(names(WalkLine(here: 0.9, closed: [0.6...0.7]).pieces()) == ["walked", "closed", "walked", "ahead"])
        #expect(WalkLine(here: 0.9, closed: [0.6...0.7]).nextClosed == nil)
        #expect(WalkLine(closed: [0.6...0.7]).nextClosed == nil)
    }

    /// Ten feet of a long trail would be no pixel of the ring.
    @Test(arguments: [0, 0.001, 0.3, 0.4999, 0.9, 0.9995]) func noClosedPartIsTooShortToSee(from: Double) throws {
        for here in [nil, 0, 0.2, 0.499, 0.5, 0.95, 1] as [Double?] {
            let line = WalkLine(here: here, closed: [from...from + 0.0005])
            let pieces = line.pieces(leastClosed: 0.04)
            let closed = try #require(pieces.first { $0.kind == .closed })
            #expect(closed.to - closed.from >= 0.04 - 1e-9 && isWhole(pieces))
            // It stays where it is, and on the side of the hiker where it is.
            #expect(closed.from <= from + 0.04 && closed.to >= from - 0.04)
            if let here, here <= from, from < 0.95 { #expect(closed.from >= here - 1e-9) }
        }
    }

    @Test func closedPartsThatTouchAreOne() {
        let line = WalkLine(here: 0.1, closed: [0.52...0.521, 0.5...0.501, 0.9...1])
        let pieces = line.pieces(leastClosed: 0.04)
        #expect(names(pieces) == ["walked", "ahead", "closed", "ahead", "closed"] && isWhole(pieces))
        #expect(line.pieces().count { $0.kind == .closed } == 3)
    }

    /// The closed part stays on the ring on the way back too.
    @Test func theWayBack() {
        let line = WalkLine(here: 0.3, closed: [0.6...0.7])
        #expect(names(line.pieces(going: .toStart)) == ["back", "rest", "closed", "rest"])
        #expect(names(line.pieces(going: .toEnd)) == ["rest", "back", "closed", "back"])
        #expect(line.way(back: 1220, of: 4000) == .toStart && line.way(back: 2700, of: 4000) == .toEnd)
        // Over another trail.
        #expect(line.way(back: 700, of: 4000) == nil && WalkLine().way(back: 1200, of: 4000) == nil)
    }
}

struct RingShapeTests {
    private let ring = RingShape(size: CGSize(width: 205, height: 251), corner: 48, inset: 6.5)

    private func isNear(_ a: CGPoint, _ x: Double, _ y: Double) -> Bool { hypot(a.x - x, a.y - y) < 0.01 }

    @Test func goesClockwiseFromTheTop() {
        #expect(isNear(ring.point(at: 0), 102.5, 6.5) && isNear(ring.point(at: 1), 102.5, 6.5))
        #expect(isNear(ring.point(at: 0.25), 198.5, 125.5))
        #expect(isNear(ring.point(at: 0.5), 102.5, 244.5))
        #expect(isNear(ring.point(at: 0.75), 6.5, 125.5))
        #expect(ring.point(at: 0.05).x > 102.5 && ring.point(at: 0.95).x < 102.5)
    }

    /// Even steps along it are even steps on the screen, also around the corners.
    @Test func isEven() {
        let points = (0...1000).map { ring.point(at: Double($0) / 1000) }
        let steps = zip(points, points.dropFirst()).map { hypot($0.x - $1.x, $0.y - $1.y) }
        #expect(steps.allSatisfy { abs($0 - ring.length / 1000) < 0.02 })
        #expect(points.allSatisfy { (6.49...198.51).contains($0.x) && (6.49...244.51).contains($0.y) })
    }

    @Test func aPieceIsDrawnFromEndToEnd() throws {
        let points = ring.points(from: 0.2, to: 0.7)
        let (start, end) = (ring.point(at: 0.2), ring.point(at: 0.7))
        let (first, last) = (try #require(points.first), try #require(points.last))
        #expect(isNear(first, start.x, start.y) && isNear(last, end.x, end.y))
        let length = zip(points, points.dropFirst()).reduce(0) { $0 + hypot($1.0.x - $1.1.x, $1.0.y - $1.1.y) }
        #expect(abs(length - ring.length / 2) < 0.5)
        #expect(ring.points(from: 0.3, to: 0.3).isEmpty)
        // Over the top.
        let over = ring.points(from: 0.95, to: 1.05)
        #expect((over.first?.x ?? 200) < 102.5 && over.contains { isNear($0, 102.5, 6.5) })
    }

    @Test func pointsWhereSomethingIs() {
        #expect(ring.place(toward: 0) == 0 || ring.place(toward: 0) > 0.9999)
        #expect(abs(ring.place(toward: 90) - 0.25) < 1e-6 && abs(ring.place(toward: 180) - 0.5) < 1e-6)
        #expect(abs(ring.place(toward: -90) - 0.75) < 1e-6 && abs(ring.place(toward: 270) - 0.75) < 1e-6)
        for turn in stride(from: -180.0, to: 180, by: 7) {
            let point = ring.point(at: ring.place(toward: turn))
            let found = atan2(point.x - 102.5, 125.5 - point.y) * 180 / .pi
            #expect(abs(found - turn) < 0.01, "\(turn)")
        }
    }

    /// The screens of older watches are smaller, and a corner can't be larger than the screen.
    @Test func anyScreenHasOne() {
        for shape in [
            RingShape(size: CGSize(width: 162, height: 197), corner: 0, inset: 6),
            RingShape(size: CGSize(width: 40, height: 40), corner: 200, inset: 4),
        ] {
            let points = shape.points(from: 0, to: 1)
            #expect(points.allSatisfy { $0.x.isFinite && $0.y.isFinite } && shape.length > 0)
        }
    }
}
