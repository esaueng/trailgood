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
    }
}

/// Which way along the walk the way back goes, when it is about as long one way as the other.
struct WayBackOnRingTests {
    /// 1,000 m around.
    private static let round = [at(0, 0), at(250, 0), at(250, 250), at(0, 250), at(0, 0)]
    private static let trail = [at(0, 0), at(500, 0)]

    /// - Parameters:
    ///   - here: How far the hiker has walked, m.
    ///   - isForward: Along the course, or the other way round.
    ///   - scale: How long the data says the walk is, for each metre of its line.
    private func way(
        _ line: [Coordinate], _ kind: RouteCourse.Kind, at here: Double, back: [Coordinate], length: Double? = nil,
        isForward: Bool = true, scale: Double = 1
    ) throws -> WalkLine.Way? {
        let course = try #require(RouteCourse(line, kind: kind))
        let whole = TrailGraph.Edge(isForward ? line : line.reversed())
        return WalkLine(here: here / whole.length).way(
            back: .init(length: length ?? TrailGraph.Edge(back).length, line: back), of: whole.length * scale,
            ahead: [whole.part(from: here, to: whole.length)], on: course)
    }

    private func part(_ line: [Coordinate], _ from: Double, _ to: Double) -> [Coordinate] {
        TrailGraph.Edge(line).part(from: from, to: to)
    }

    @Test(arguments: [true, false]) func aLoopPastItsMiddle(isForward: Bool) throws {
        let round = isForward ? Self.round : Self.round.reversed()
        #expect(
            try way(Self.round, .loop, at: 520, back: part(round, 520, 1000), isForward: isForward) == .toEnd)
        // Something closed can make the longer one the way back.
        #expect(try way(Self.round, .loop, at: 520, back: part(round, 520, 0), isForward: isForward) == .toStart)
        #expect(try way(Self.round, .loop, at: 480, back: part(round, 480, 0), isForward: isForward) == .toStart)
    }

    @Test(arguments: [true, false]) func exactlyInTheMiddle(isForward: Bool) throws {
        let round = isForward ? Self.round : Self.round.reversed()
        #expect(
            try way(Self.round, .loop, at: 500, back: part(round, 500, 1000), isForward: isForward) == .toEnd)
        #expect(try way(Self.round, .loop, at: 500, back: part(round, 500, 0), isForward: isForward) == .toStart)
    }

    /// The place on the walk is a few steps older than the way back.
    @Test func aFewStepsLater() throws {
        #expect(try way(Self.round, .loop, at: 490, back: part(Self.round, 510, 1000)) == .toEnd)
        #expect(try way(Self.round, .loop, at: 490, back: part(Self.round, 510, 0)) == .toStart)
    }

    /// The same trail twice. At its far end both are true.
    @Test func thereAndBack() throws {
        let line = Self.trail + [at(0, 0)]
        for here in [200.0, 400, 480] {
            #expect(try way(line, .thereAndBack, at: here, back: part(Self.trail, here, 0)) == .toStart)
        }
        for here in [500.0, 520, 600, 800] {
            #expect(try way(line, .thereAndBack, at: here, back: part(Self.trail, 1000 - here, 0)) == .toEnd)
        }
    }

    /// As long as the walk would be, but over another trail. Nothing wrong is drawn.
    @Test func anotherWay() throws {
        let across = [at(250, 250), at(400, 250), at(400, 0), at(0, 0)]
        #expect(try way(Self.round, .loop, at: 500, back: across, length: 500) == nil)
        // It sets off along the walk, and is far too short to go on along it.
        #expect(try way(Self.round, .loop, at: 300, back: part(Self.round, 300, 700), length: 300) == nil)
    }

    /// Its two legs come together to 8 m at the far end, so there the lines set off beside each other, and both ways are about
    /// as long. It is never the wrong one, however the length of the walk was measured.
    @Test(arguments: [0.96, 0.97, 1, 1.03, 1.04], [true, false])
    func twoLegsBesideEachOther(scale: Double, isForward: Bool) throws {
        let line = [at(0, 50), at(0, 0), at(452, 46), at(452, 54), at(0, 100), at(0, 50)]
        let walk = isForward ? line : line.reversed()
        let length = TrailGraph.Edge(walk).length
        #expect(abs(length - 1016.7) < 1)
        func ways(at here: Double) throws -> [WalkLine.Way?] {
            try [0, length].map {
                try way(line, .loop, at: here, back: part(walk, here, $0), isForward: isForward, scale: scale)
            }
        }
        for here in [498.0, 502, 508, 514, 518] { #expect(try ways(at: here) == [nil, nil], "\(here)") }
        // Where the legs are further apart it is sure again.
        #expect(try ways(at: 490) == [.toStart, .toEnd] && ways(at: 527) == [.toStart, .toEnd])
        for here in [300.0, 400, 600, 700] {
            let ways = try ways(at: here)
            #expect(here < 508 ? ways[0] == .toStart && ways[1] != .toStart : ways[1] == .toEnd && ways[0] != .toEnd)
        }
    }

    /// The way back can leave the walk at any time, and then the other leg is the one that is still beside it.
    @Test(arguments: [(365.0, 435.0), (400, 470), (445, 478)], [0.97, 1, 1.03])
    func aShortcutBesideTheOtherLeg(detour: (from: Double, to: Double), scale: Double) throws {
        let line = [
            at(0, 0), at(detour.from, 0), at(detour.from, -20), at(detour.to, -20), at(detour.to, 0), at(500, 0),
            at(500, 8), at(0, 8), at(0, 0),
        ]
        // 40 m more than straight on.
        #expect(try way(line, .loop, at: 520, back: [at(480, 0), at(0, 0)], scale: scale) == nil)
    }

    /// A longer detour that the way back leaves out makes it as long as the other way round would be.
    @Test(arguments: [0.97, 1, 1.03]) func aShortcutThatChangesTheLength(scale: Double) throws {
        // It begins 10 m along the second leg, and 588 m of it are walked.
        let line = [
            at(10, 8), at(0, 8), at(0, 0), at(300, 0), at(300, -37.5), at(400, -37.5), at(400, 0), at(500, 0),
            at(500, 8), at(10, 8),
        ]
        let back = [at(495, 0), at(0, 0), at(0, 8), at(10, 8)]
        #expect(try way(line, .loop, at: 588, back: back, scale: scale) == nil)
    }

    /// Two legs can begin as one trail and part later, and the way back stays on the one that the length doesn't tell.
    @Test(arguments: [0.97, 1, 1.03]) func twoLegsThatPartLater(scale: Double) throws {
        let line = [
            at(0, 0), at(250, 0), at(250, -65), at(300, -65), at(300, 0), at(510, 0), at(510, 1), at(430, 1),
            at(400, 21),
            at(0, 21), at(0, 0),
        ]
        for back in [[at(500, 0), at(0, 0)], [at(500, 0), at(300, 0), at(250, 0), at(0, 0)]] {
            #expect(try way(line, .loop, at: 630, back: back, scale: scale) == nil)
        }
    }

    /// However short the piece is that a detour leaves out, and also right at the beginning of the walk.
    @Test(arguments: [244.0, 6, 0], [3.0, 8, 18, 50]) func aNarrowDetour(from: Double, wide: Double) throws {
        let line = [
            at(0, 0), at(from, 0), at(from, -65), at(from + wide, -65), at(from + wide, 0), at(505, 0), at(330, 0),
            at(330, 15), at(322, 15), at(322, 0), at(0, 0),
        ]
        for back in [[at(495, 0), at(0, 0)], [at(495, 0), at(300, 0), at(260, 0), at(0, 0)]] {
            #expect(try way(line, .loop, at: 625, back: back) == nil)
        }
    }

    /// Where a closed walk begins, its first and its last metre are one leg and not two.
    @Test func theBeginningIsOneLeg() throws {
        let line = [
            at(0, 0), at(70, 0), at(70, 30), at(0, 30), at(0, 0), at(0, -100), at(-100, -100), at(-100, -1), at(45, -1),
            at(45, -60), at(0, -60), at(0, 0),
        ]
        let course = try #require(RouteCourse(line, kind: .loop))
        #expect(!course.isWalkedTwice([at(0, -1), at(60, -1), at(70, 0), at(70, 30), at(0, 30), at(0, 0)]))
    }

    /// The trail to a loop, with other points on the way out than on the way in and on the map: up to 1 m to the side.
    @Test(arguments: [0.96, 1, 1.04], [0.5, 1]) func theSameTrailDrawnOtherwise(scale: Double, aside: Double) throws {
        let isIn = stride(from: 290.0, to: 0, by: -10).map {
            at($0, $0.truncatingRemainder(dividingBy: 20) == 0 ? aside : -aside)
        }
        let line = [at(0, 0), at(300, 0), at(300, 150), at(450, 150), at(450, 0), at(300, 0)] + isIn + [at(0, 0)]
        let length = TrailGraph.Edge(line).length
        for here in [30.0, 47, 120, 185, 280] {
            let back = [at(here, 0), at(0, 0)]
            #expect(try way(line, .loop, at: here, back: back, scale: scale) == .toStart, "\(here)")
            #expect(try way(line, .loop, at: length - here, back: back, scale: scale) == .toEnd, "\(here)")
        }
    }

    /// 3 km to a loop, on a walk of 16 km with a point every 5 m. It is asked again with every place of the hiker.
    @Test func aLongTrailToALoopIsCheap() throws {
        let stem = stride(from: 0.0, through: 3000, by: 5).map { at($0, 20 * sin($0 / 60)) }
        let end = 20 * sin(50.0)
        let round = stride(from: 5.0, to: 10000, by: 5).map {
            let turn = $0 / 10000 * 2 * .pi
            return at(3000 + 1592 * (1 - cos(turn)), end + 1592 * sin(turn))
        }
        let line = stem + round + stem.reversed()
        let course = try #require(RouteCourse(line, kind: .loop))
        let back = part(line, 2900, 0)
        let whole = TrailGraph.Edge(line)
        let walk = WalkLine(here: 2900 / whole.length)
        let ahead = [whole.part(from: 2900, to: whole.length)]
        let clock = ContinuousClock()
        var ways: Set<WalkLine.Way?> = []
        let time = clock.measure {
            for _ in 0..<20 {
                ways.insert(
                    walk.way(back: .init(length: 2900, line: back), of: whole.length, ahead: ahead, on: course))
            }
        }
        #expect(ways == [.toStart])
        let twice = clock.measure { for _ in 0..<20 { _ = course.isWalkedTwice(back) } }
        print("COST of the ring's way back, each time: \(time / 20), of that the whole trail: \(twice / 20)")
        // Far more than it takes, also on a busy Mac.
        #expect(time / 20 < .milliseconds(250))
    }

    /// The trail that leads to a loop is walked twice, and there the length tells which time it is.
    @Test(arguments: [0.96, 1, 1.04], [true, false]) func theTrailToALoop(scale: Double, isForward: Bool) throws {
        let line = [
            at(0, 0), at(200, 0), at(200, 150), at(350, 150), at(350, 0), at(200, 0), at(0, 0),
        ]
        let walk = isForward ? line : line.reversed()
        for here in [15.0, 30, 50, 120, 185] {
            let back = part(line, here, 0)
            #expect(
                try way(line, .loop, at: here, back: back, isForward: isForward, scale: scale) == .toStart, "\(here)")
            #expect(
                try way(line, .loop, at: 1000 - here, back: back, isForward: isForward, scale: scale) == .toEnd,
                "\(here)")
        }
        // Around the loop itself, too.
        #expect(try way(line, .loop, at: 300, back: part(walk, 300, 0), isForward: isForward, scale: scale) == .toStart)
        #expect(
            try way(line, .loop, at: 700, back: part(walk, 700, 1000), isForward: isForward, scale: scale) == .toEnd)
    }

    /// At its very tip two legs of a loop are one place.
    @Test(arguments: [498.0, 499.5, 500]) func aShortcutFromTheTip(east: Double) throws {
        let line = [
            at(0, 0), at(440, 0), at(440, -20), at(496, -20), at(496, 0), at(500, 0), at(500, 2), at(0, 2), at(0, 0),
        ]
        #expect(try way(line, .loop, at: east + 40, back: [at(east, 0), at(460, -7), at(0, 0)]) == nil)
    }

    /// Where they stay beside each other to the end nobody can tell, unless they are the same trail and the length is clear.
    @Test(arguments: [0.96, 1, 1.04], [1.0, 6]) func twoLegsThatNeverPart(scale: Double, apart: Double) throws {
        let line = [at(0, apart / 2), at(0, 0), at(500, 0), at(500, apart), at(0, apart), at(0, apart / 2)]
        for here in [490.0, 498, 502, 510] {
            #expect(try way(line, .loop, at: here, back: part(line, here, 0), scale: scale) == nil)
        }
        let isSame = apart < 2
        #expect(try way(line, .loop, at: 300, back: part(line, 300, 0), scale: scale) == (isSame ? .toStart : nil))
        let length = TrailGraph.Edge(line).length
        #expect(try way(line, .loop, at: 700, back: part(line, 700, length), scale: scale) == (isSame ? .toEnd : nil))
    }

    /// Whatever the data says about its length, on both sides of the far end.
    @Test(arguments: [0.95, 0.97, 1.03, 1.05]) func thereAndBackMeasuredOtherwise(scale: Double) throws {
        let line = Self.trail + [at(0, 0)]
        for here in [200.0, 400, 480, 490, 499] {
            #expect(try way(line, .thereAndBack, at: here, back: part(Self.trail, here, 0), scale: scale) == .toStart)
        }
        for here in [500.0, 501, 510, 520, 600, 800] {
            #expect(
                try way(line, .thereAndBack, at: here, back: part(Self.trail, 1000 - here, 0), scale: scale) == .toEnd)
        }
    }

    /// All of a loop is ahead at its beginning, whichever way round the hiker goes. Then only its length can tell.
    @Test func atTheBeginningOfALoop() throws {
        let course = try #require(RouteCourse(Self.round, kind: .loop))
        func way(at here: Double) -> WalkLine.Way? {
            WalkLine(here: here / 1000).way(
                back: .init(length: 1000 * min(here / 1000, 0.5), line: part(Self.round, here, 0)), of: 1000,
                ahead: [Self.round], on: course)
        }
        #expect(way(at: 100) == .toStart && way(at: 500) == nil)
        #expect(
            WalkLine().way(
                back: .init(length: 100, line: part(Self.round, 100, 0)), of: 1000, ahead: [Self.round], on: course)
                == nil)
    }
}

struct RingShapeTests {
    private let ring = RingShape(width: 205, height: 251, corner: 48, inset: 6.5)

    private func isNear(_ a: RingShape.Point, _ x: Double, _ y: Double) -> Bool { hypot(a.x - x, a.y - y) < 0.01 }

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
            RingShape(width: 162, height: 197, corner: 0, inset: 6),
            RingShape(width: 40, height: 40, corner: 200, inset: 4),
        ] {
            let points = shape.points(from: 0, to: 1)
            #expect(points.allSatisfy { $0.x.isFinite && $0.y.isFinite } && shape.length > 0)
        }
    }
}
