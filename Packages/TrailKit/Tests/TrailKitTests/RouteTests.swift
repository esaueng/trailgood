import Foundation
import Testing

@testable import TrailKit

/// A hike with its closures, for a network of several.
func hike(
    _ id: String, _ lines: [[Coordinate]], closed: [[Coordinate]] = [], status: Hike.Access.Status? = nil,
    isPlaced: Bool = true, reasons: [String] = [], parking: [Coordinate] = []
) -> Hike {
    Hike(
        id: id, name: id.capitalized, place: "Alpena", shape: .network, trailMiles: 1,
        access: .init(
            status: status ?? (closed.isEmpty ? .noClosureListed : .partlyClosed), closedMiles: 0, notes: [],
            season: [], isPlaced: isPlaced, reasons: reasons),
        parking: parking.map { .init(name: nil, coordinate: $0) }, sources: [], confidence: .unverified, issues: [],
        lines: lines, sections: closed.isEmpty ? [] : [.init(kind: .closed, lines: closed)])
}

/// A square of 400 m with a trail across its middle, from west to east.
let west = [at(0, 200), at(0, 0), at(200, 0), at(400, 0), at(400, 200)]
let north = [at(0, 200), at(0, 400), at(200, 400), at(400, 400), at(400, 200)]
let middle = [at(0, 200), at(200, 200), at(400, 200)]
let bridge = [at(150, 0), at(250, 0)]
let square = [west, north, middle]

func route(_ line: [Coordinate]) -> Route { Route(name: "Test", savedAt: 0, line: line) }

/// The points of `line` less than `limit` m from any of `others`.
private func near(_ line: [Coordinate], _ others: [[Coordinate]], within limit: Double) -> Bool {
    let edge = TrailGraph.Edge(line)
    return stride(from: 0, through: edge.length, by: 2).contains { offset in
        others.contains { edge.point(at: offset).distance(to: $0) < limit }
    }
}

struct RouteBuilderTests {
    private func builder(_ hikes: [Hike], _ places: [Coordinate]) -> RouteBuilder {
        var builder = RouteBuilder(network: TrailNetwork(hikes: hikes))
        for place in places { #expect(builder.add(place, within: 20) == nil) }
        return builder
    }

    @Test func followsTheShortestWayFromTapToTap() {
        let route = builder([hike("a", square)], [at(3, 205), at(300, 5)])
        // From the junction and not from 5 m beside it.
        #expect(abs(route.length - 500) < 1)
        #expect(route.line.first?.distance(to: at(0, 200)) ?? 99 < 1)
    }

    @Test func undoesOneTapAtATime() {
        var route = builder([hike("a", square)], [at(0, 200), at(200, 200), at(400, 200)])
        #expect(abs(route.length - 400) < 1)
        route.undo()
        #expect(abs(route.length - 200) < 1)
        route.undo()
        #expect(!route.isRoute && !route.isEmpty)
        #expect(route.stops.count == 1 && route.stops.first == route.start)
        route.undo()
        #expect(route.isEmpty && route.stops.isEmpty)
        route.undo()
    }

    @Test func goesBackTheSameWayAndAlongTheRestOfALoop() throws {
        var there = builder([hike("a", square)], [at(0, 200), at(400, 200)])
        #expect(abs(try #require(there.lengthThereAndBack) - 800) < 1)
        // Both ways round are as long, so it takes one of them.
        #expect(abs(try #require(there.lengthOfLoop) - 1200) < 1)
        var round = there
        there.goBack()
        #expect(route(there.line).shape == .thereAndBack)
        #expect(there.lengthThereAndBack == nil && there.lengthOfLoop == nil)
        round.closeLoop()
        #expect(route(round.line).shape == .loop)
        #expect(abs(round.length - 1200) < 1)
        round.undo()
        #expect(abs(round.length - 400) < 1)
    }

    @Test func offersNoLoopWhereThereIsOnlyTheWayBack() {
        let route = builder([hike("a", [[at(0, 0), at(1000, 0)]])], [at(0, 0), at(700, 0)])
        #expect(route.lengthThereAndBack != nil)
        #expect(route.lengthOfLoop == nil)
    }

    @Test func crossesFromOneHikeToAnother() {
        // The second hike shares a part of the first one's trail, and begins 6 m beside it.
        let a = hike("a", [[at(0, 0), at(500, 0), at(1000, 0)]])
        let b = hike("b", [[at(500, 0), at(1000, 0)], [at(800, 6), at(800, 300)]])
        let route = builder([a, b], [at(0, 0), at(800, 300)])
        #expect(abs(route.length - 1100) < 2)
        #expect(route.hikes.map(\.id) == ["a", "b"])
        // The shared part is there once.
        #expect(abs(route.network.graph.length - 1294) < 2)
    }

    // MARK: Closures

    @Test func neverLeadsOverAClosedPart() {
        let hikes = [hike("a", square, closed: [bridge], reasons: ["Bridge out"])]
        var route = builder(hikes, [at(100, 0), at(300, 0)])
        // 200 m over the bridge, and 800 m round it.
        #expect(abs(route.length - 1000) < 1)
        #expect(!near(route.line, [[at(160, 0), at(200, 0), at(240, 0)]], within: 5))
        #expect(route.add(at(200, 5), within: 20) == .closed(["Bridge out"]))
        #expect(abs(route.length - 1000) < 1)
        // At its end the open trail is meant.
        #expect(route.add(at(149, 0), within: 20) == nil)
    }

    /// Shorter than two trails are apart that still meet. The banks are drawn as one line, as one for each side, and with
    /// another trail that ends on or beside the bridge.
    @Test(arguments: [
        [[at(0, 0), at(400, 0)]], [[at(0, 0), at(200, 0)], [at(200, 0), at(201.8, 0)], [at(201.8, 0), at(400, 0)]],
        [[at(0, 0), at(400, 0)], [at(200.9, 0), at(200.9, 300)]],
        [[at(0, 0), at(400, 0)], [at(200.9, 1.5), at(200.9, 300)]],
        [[at(0, 0), at(200, 0)], [at(200, 0), at(201.8, 0)], [at(203, 0.5), at(400, 0)]],
    ]) func aVeryShortClosedFootbridgeIsNotCrossed(_ lines: [[Coordinate]]) {
        let footbridge = [at(200, 0), at(201.8, 0)]
        let saved = route([at(50, 0), at(200, 0), at(201.8, 0), at(350, 0)])
        #expect(TrailNetwork(hikes: [hike("a", lines)]).plan(saved).isReady)
        let shut = TrailNetwork(hikes: [hike("a", lines, closed: [footbridge])])
        var route = builder([hike("a", lines, closed: [footbridge])], [at(50, 0)])
        #expect(route.add(at(350, 0), within: 20) == .noWay(isClosed: true))
        let plan = shut.plan(saved)
        #expect(!plan.isReady && !plan.closed.isEmpty)
        #expect(plan.hike.route == nil)
        // Neither does the way back during a hike.
        let graph = TrailGraph(lines: lines, closed: [footbridge])
        let start = graph.nearest(to: at(50, 0)).map(graph.origin)
        #expect(start.flatMap { graph.distance(from: $0, to: graph.nearest(to: at(350, 0))!) } == nil)
        // Round it there is a way.
        let round = lines + [[at(100, 0), at(100, 100), at(300, 100), at(300, 0)]]
        var other = builder([hike("a", round, closed: [footbridge])], [at(50, 0), at(350, 0)])
        #expect(abs(other.length - 500) < 2)
        other.undo()
    }

    /// The closed part begins a little past the junction, as two sources are never the same to the foot.
    @Test func aJunctionWhereAClosedPartBeginsStaysOne() {
        let lines = [[at(0, 0), at(400, 0)], [at(200, 0), at(200, 300)]]
        for start in [198.5, 200, 201.5] {
            let shut = hike("a", lines, closed: [[at(start, 0), at(300, 0)]])
            let route = builder([shut], [at(100, 0), at(200, 200)])
            #expect(abs(route.length - 300) < 3, "\(start)")
        }
    }

    /// On the trail the app says so, also where one of the trails has nobody who reports closures.
    @Test func aRouteKnowsHowOldItsClosuresAre() {
        let read = Date(timeIntervalSince1970: 1_800_000_000)
        var (old, newer, unknown) = (hike("a", [west]), hike("b", [north]), hike("c", [middle], status: .unknown))
        (old.access.asOf, newer.access.asOf) = (read, read + 86_400)
        unknown.access.asOf = nil
        let network = TrailNetwork(hikes: [old, newer, unknown])
        let mixed = network.plan(route(west + middle.reversed().dropFirst()))
        #expect(Set(mixed.along.map(\.id)) == ["a", "c"])
        #expect(mixed.hike.access.status == .unknown && mixed.hike.access.asOf == read)
        #expect(mixed.hike.access.age(at: read + ClosureAge.limit + 60).isOld)
        #expect(network.plan(route(west + north.reversed().dropFirst())).hike.access.asOf == read)
        #expect(network.plan(route(middle)).hike.access.asOf == nil)
    }

    /// Two hikes draw the trail in the middle of the square a few feet apart.
    @Test(arguments: [2.0, 6]) func aClosureCountsForEveryCopyOfATrail(apart: Double) {
        let copy = [at(0, 200), at(20, 200 + apart), at(380, 200 + apart), at(400, 200)]
        let hikes = { (shut: Hike) in [hike("a", [west, north, copy]), shut] }
        let along = route([at(0, 200), at(20, 200 + apart), at(380, 200 + apart), at(400, 200)])
        #expect(TrailNetwork(hikes: hikes(hike("b", [middle]))).plan(along).isReady)

        let unplaced = hikes(hike("b", [middle], status: .partlyClosed, isPlaced: false))
        var route = builder(unplaced, [at(0, 100)])
        #expect(route.add(at(200, 200 + apart + 5), within: 20) == .unplaced(hike: "B"))
        #expect(route.add(at(400, 300), within: 20) == nil)
        // 600 m through the middle, 800 m round it.
        #expect(abs(route.length - 800) < 1)
        #expect(!TrailNetwork(hikes: unplaced).plan(along).isReady)
        #expect(TrailNetwork(hikes: unplaced).plan(along).unplaced == ["B"])

        // Only the part beside the closed one.
        let part = [at(150, 200), at(250, 200)]
        let placed = hikes(hike("b", [middle], closed: [part], reasons: ["Bridge out"]))
        var other = builder(placed, [at(50, 200 + apart)])
        #expect(other.add(at(200, 200 + apart + 5), within: 20) == .closed(["Bridge out"]))
        #expect(other.add(at(120, 200 + apart + 5), within: 20) == nil)
        #expect(other.add(at(350, 200 + apart), within: 20) == nil)
        #expect(!near(other.line, [part], within: apart + 1))
        #expect(!TrailNetwork(hikes: placed).plan(along).isReady)
    }

    /// However short the closed part is, and however short the piece of trail that both share.
    @Test(arguments: [1.8, 20]) func aShortClosureCountsForACopyToo(length: Double) {
        let shut = hike("b", [[at(0, 0), at(400, 0)]], closed: [[at(200, 0), at(200 + length, 0)]])
        let copies: [[[Coordinate]]] = [
            [[at(0, 2), at(400, 2)]],
            [[at(0, 6), at(400, 6)]],
            // Three pieces, and the closed part is on the short one.
            [[at(0, 2), at(195, 2)], [at(195, 2), at(225, 2)], [at(225, 2), at(400, 2)]],
            // Only the bridge and a little before and after it is the same.
            [[at(100, 100), at(190, 2), at(230, 2), at(320, -100)]],
        ]
        for copy in copies {
            let hikes = [hike("a", copy), shut]
            let (start, end) = (copy[0][0], copy[copy.count - 1].last!)
            #expect(TrailNetwork(hikes: [hikes[0]]).plan(route(copy.flatMap(\.self))).isReady)
            var route = RouteBuilder(network: TrailNetwork(hikes: [hikes[0], shut]))
            #expect(route.add(start, within: 1) == nil)
            #expect(route.add(end, within: 1) == .noWay(isClosed: true), "\(copy)")
            let plan = TrailNetwork(hikes: hikes).plan(TrailKitTests.route(copy.flatMap(\.self)))
            #expect(!plan.isReady && abs(plan.closedLength - length) < 2, "\(plan.closedLength)")
        }
    }

    /// The copy has junctions of its own, just before the closed part and just after it.
    @Test(arguments: [2.0, 6]) func aCopyIsClosedWhereverItsJunctionsAre(apart: Double) {
        let shut = hike("b", [[at(0, 0), at(220, 0)]], closed: [[at(101, 0), at(121, 0)]])
        let sides = [[at(100, apart), at(100, 100)], [at(124, apart), at(124, 100)]]
        for copy in [
            [[at(0, apart), at(220, apart)]],
            [[at(0, apart), at(100, apart)], [at(100, apart), at(124, apart)], [at(124, apart), at(220, apart)]],
            [[at(0, apart), at(110, apart)], [at(110, apart), at(112, apart)], [at(112, apart), at(220, apart)]],
        ] {
            var route = builder([hike("a", copy + sides), shut], [at(0, apart)])
            #expect(route.add(at(220, apart), within: 1) == .noWay(isClosed: true), "\(copy)")
            #expect(route.add(at(100, 100), within: 1) == nil)
        }
    }

    /// A copy that turns off right after the closed part shares it. One that turns off where it begins does not.
    @Test(arguments: [27.0, 45, 90]) func aCopyThatTurnsOffAtAClosedPart(angle: Double) {
        func copy(turningAt x: Double) -> Hike {
            let (east, north) = (200 * cos(angle * .pi / 180), 200 * sin(angle * .pi / 180))
            return hike("a", [[at(0, 2), at(x, 2), at(x + east, 2 + north)]])
        }
        for length in [1.8, 40] {
            let shut = hike("b", [[at(0, 0), at(400, 0)]], closed: [[at(200, 0), at(200 + length, 0)]])
            for (x, isShut) in [(200 + length + 1, true), (200, false), (198, false)] {
                let trail = copy(turningAt: x)
                var route = builder([trail, shut], [at(0, 2)])
                let refusal = route.add(trail.lines[0][2], within: 1)
                #expect(refusal == (isShut ? .noWay(isClosed: true) : nil), "\(length) m, turning at \(x)")
            }
        }
    }

    /// A copy that begins beside the closed part is closed from its first step, for whoever comes from a side trail.
    @Test(arguments: [100.0, 101.2, 102.4]) func aCopyIsClosedFromItsVeryEnd(start: Double) {
        let shut = hike("b", [[at(0, 0), at(250, 0)]], status: .closed)
        let trail = hike("a", [[at(start, 2), at(200, 2)], [at(start, 2), at(start, 50)]])
        for network in [TrailNetwork(hikes: [trail, shut]), TrailNetwork(hikes: [shut, trail])] {
            var route = RouteBuilder(network: network)
            #expect(route.add(at(start, 50), within: 1) == nil)
            #expect(route.add(at(start + 0.4, 2), within: 0.1) != nil)
            #expect(network.graph.edges.filter { !$0.isClosed }.allSatisfy { abs($0.length - 48) < 0.1 })
        }
    }

    /// Also when it goes on past the closed part a few feet later.
    @Test func aCopyIsClosedForTheLastFewFeetToo() {
        let shut = hike("b", [[at(0, 0), at(250, 0)]], closed: [[at(50, 0), at(103, 0)]])
        let trail = hike("a", [[at(100, 2), at(200, 2)], [at(100, 2), at(100, 50)]])
        var route = builder([trail, shut], [at(100, 50)])
        #expect(route.add(at(101.5, 2), within: 0.5) != nil)
        #expect(route.add(at(200, 2), within: 1) == .noWay(isClosed: true))
    }

    /// Between two places where both are the same, one goes a way round that the other doesn't have.
    @Test func aWayRoundFarFromTheClosedPartStaysOpen() throws {
        let shut = hike("b", [[at(0, 0), at(200, 0)]], closed: [[at(50, 0), at(150, 0)]])
        let round = [at(0, 2), at(87, 2), at(92, 13), at(97, 13), at(102, 2), at(200, 2)]
        let network = TrailNetwork(hikes: [hike("a", [round, [at(94, 13), at(94, 100)]]), shut])
        let start = try #require(network.graph.nearest(to: at(95, 13)))
        let end = try #require(network.graph.nearest(to: at(94, 100)))
        #expect(!network.graph.isClosed(at: start))
        #expect(network.graph.distance(from: network.graph.origin(at: end), to: start).map { abs($0 - 88) < 1 } == true)
        // Nobody gets through on it.
        var route = RouteBuilder(network: network)
        #expect(route.add(at(0, 2), within: 1) == nil)
        #expect(route.add(at(200, 2), within: 1) == .noWay(isClosed: true))
        #expect(route.add(at(94, 100), within: 1) == .noWay(isClosed: true))
    }

    /// Just too far away to be the same, a way round comes back to the closed part for a step or two.
    @Test(arguments: [100.0, 99.1, 101.3], [0.05, 0.5, 1]) func aWayRoundThatComesBackIsClosedThere(
        at dip: Double, half: Double
    ) {
        let copy = [
            at(0, 2), at(80, 2), at(87, 10.1), at(dip - half - 0.5, 10.1), at(dip - half, 9.9), at(dip + half, 9.9),
            at(dip + half + 0.5, 10.1), at(113, 10.1), at(120, 2), at(200, 2),
        ]
        let shut = hike("b", [[at(0, 0), at(200, 0)]], closed: [[at(50, 0), at(150, 0)]])
        for line in [copy, copy.reversed()] {
            var route = builder([hike("a", [line]), shut], [at(92, 10.1)])
            #expect(route.add(at(108, 10.1), within: 1) == .noWay(isClosed: true))
        }
    }

    /// At the very limit, on straight lines of many miles. Further north a degree is less wide.
    @Test(arguments: [
        (5000.0, 9.999, 1000.0...4000), (5000, 10.001, 1000...4000), (20000, 10.028, 18500...19500),
        (20000, 9.999, 500...1500),
    ]) func aLongCopyIsTheSameDrawnTheOtherWay(length: Double, side: Double, closed: ClosedRange<Double>) {
        let copy = [at(9, -20), at(side, 0), at(side, length), at(9, length + 20)]
        let part = [at(0, closed.lowerBound), at(0, closed.upperBound)]
        let shut = hike("b", [[at(0, 0), at(0, length)]], closed: [part])
        for line in [copy, copy.reversed()] {
            var route = builder([hike("a", [line]), shut], [at(side, closed.lowerBound - 500)])
            #expect(route.add(at(side, closed.upperBound + 500), within: 1) == .noWay(isClosed: true))
        }
        // One clearly further away stays open.
        var other = builder([hike("a", [[at(10.1, 0), at(10.1, length)]]), shut], [at(10.1, closed.lowerBound - 500)])
        #expect(other.add(at(10.1, closed.upperBound + 500), within: 1) == nil)
    }

    /// Both straight north, so that only the gap between them says that they belong together.
    @Test func aLongCopyBesideAClosedPartFarNorthIsClosed() {
        func line(_ latitudes: [Double], _ longitude: Double) -> [Coordinate] {
            latitudes.map { Coordinate(latitude: $0, longitude: longitude) }
        }
        let (all, closed) = ([48.7, 48.8796842087], [48.8777057039, 48.8786050242])
        let shut = hike("b", [line(all, -100)], closed: [line(closed, -100)])
        let copy = line(all, -99.9998633192)
        let taps = line([48.8775, 48.8788], -99.9998633192)
        for drawn in [copy, copy.reversed()] {
            var route = builder([hike("a", [drawn]), shut], [taps[0]])
            #expect(route.add(taps[1], within: 1) == .noWay(isClosed: true))
        }
    }

    /// Where a closed part ends, others begin, drawn a little over its last steps. They are no copy of it, and the way from
    /// one to the other stays open.
    @Test(arguments: [0.0, 2, 4, 4.9], [5.0, 9.98]) func aJunctionAtTheEndOfAClosedPartStaysOpen(
        over: Double, side: Double
    ) {
        let shut = hike("b", [[at(0, 0), at(100, 0)]], closed: [[at(50, 0), at(100, 0)]])
        let north = hike("c", [[at(100 - over, 200), at(100 - over, side)]])
        let east = hike("a", [[at(100 - over, side), at(300, side)]])
        for hikes in [[shut, north, east], [east, north, shut]] {
            var route = builder(hikes, [at(100 - over, 150)])
            #expect(route.add(at(200, side), within: 1) == nil)
        }
    }

    /// 10 m on the real shape of the earth is up to 10.04 m on a sphere.
    @Test func aCopyAtTheLimitOnTheRealEarthIsClosed() {
        func line(_ latitude: Double, _ longitudes: [Double] = [-80.5, -80.49]) -> [Coordinate] {
            longitudes.map { Coordinate(latitude: latitude, longitude: $0) }
        }
        let shut = hike("b", [line(26)], closed: [line(26, [-80.496, -80.494])])
        let copy = 26.0000901119
        var route = builder([hike("a", [line(copy)]), shut], [line(copy)[0]])
        #expect(route.add(line(copy)[1], within: 1) == .noWay(isClosed: true))
    }

    /// The same for a slanted trail drawn in many small steps, a hair within the limit on either side.
    @Test(arguments: [
        (14.142191118591729, 53.7...56.5, true), (-14.142194037593505, 50...52, true), (14.142, 50...52, true),
        (-14.142, 50...52, true), (14.29, 53.7...56.5, false), (-14.29, 50...52, false),
    ]) func aSlantedCopyAtTheLimitIsClosed(side: Double, closed: ClosedRange<Double>, isClosed: Bool) {
        let part = [closed.lowerBound, closed.upperBound].map { at($0, $0) }
        let shut = hike("b", [[at(0, 0), at(100, 100)]], closed: [part])
        let copy = stride(from: 0.0, through: 100, by: 0.25).map { at($0 + side, $0) }
        for line in [copy, copy.reversed()] {
            var route = builder([hike("a", [line]), shut], [at(35 + side, 35)])
            #expect(route.add(at(75 + side, 75), within: 1) == (isClosed ? .noWay(isClosed: true) : nil))
        }
    }

    /// The banks are nearly in the same place, but the closed part leads round from one to the other.
    @Test(arguments: [
        [at(200, 0), at(200.7, 0.5), at(200.7, 0.9), at(200, 0.4)],
        // 11.5 m, and the banks 1.5 m apart.
        [at(200, 0), at(205, 0), at(205, 1.5), at(200, 1.5)],
    ]) func aTightClosedBendIsNotCutShort(_ bend: [Coordinate]) {
        let lines = [[at(0, 0)] + bend + [at(0, 60)]]
        let shut = hike("a", lines, closed: [bend])
        var route = builder([shut], [at(50, 0)])
        #expect(route.add(at(20, 54), within: 3) == .noWay(isClosed: true))
        // Nor is it on another hike's map, with the whole bend moved to the side.
        let moved = lines.map { $0.map { Coordinate(latitude: $0.latitude, longitude: $0.longitude + 3e-5) } }
        var other = builder([hike("b", moved), shut], [moved[0][0]])
        #expect(other.add(moved[0].last!, within: 1) == .noWay(isClosed: true))
    }

    /// The crossing is none for the map, but there is a junction a little further on.
    @Test(arguments: [27.0, 45]) func aCrossingNearAJunctionStaysOpen(angle: Double) {
        let shut = hike("shut", [[at(-300, 0), at(300, 0)]], status: .closed)
        func on(_ far: Double) -> Coordinate { at(far * cos(angle * .pi / 180), far * sin(angle * .pi / 180)) }
        let across = hike("across", [[on(-300), on(300)], [on(22), at(-100, 200)]])
        let network = TrailNetwork(hikes: [across, shut])
        #expect(network.graph.edges.filter { $0.owners == [0] }.allSatisfy { !$0.isClosed })
        #expect(abs(builder([across, shut], [on(-300), on(300)]).length - 600) < 1)
    }

    /// However it crosses: nobody walks along the closed one there.
    @Test(arguments: [90.0, 45, 27, 20]) func aTrailThatCrossesAClosedOneIsAnother(angle: Double) {
        let shut = hike("shut", [[at(-300, 0), at(300, 0)]], status: .partlyClosed, isPlaced: false)
        let (x, y) = (300 * cos(angle * .pi / 180), 300 * sin(angle * .pi / 180))
        let across = hike("across", [[at(-x, -y), at(x, y)]])
        let network = TrailNetwork(hikes: [across, shut])
        #expect(network.graph.edges.filter { $0.owners == [0] }.allSatisfy { !$0.isClosed })
        #expect(abs(builder([across, shut], [at(-x, -y), at(x, y)]).length - 600) < 1)
    }

    /// Whatever can be saved can be opened again, however short it is.
    @Test(arguments: [2.0, 5, 6, 9, 11, 15, 19, 21, 30, 60]) func aFewStepsAreNoRouteYet(steps: Double) {
        let network = TrailNetwork(hikes: [hike("a", square)])
        func check(_ route: RouteBuilder, _ length: Double) {
            #expect(abs(route.length - length) < 0.1)
            #expect(route.isRoute == (length > 20), "\(length)")
            guard route.isRoute else { return }
            let plan = network.plan(Route(name: "", savedAt: 0, line: route.line))
            #expect(plan.isReady, "\(length)")
            #expect(abs(plan.route.length - length) < 1)
        }
        var route = RouteBuilder(network: network)
        for place in [at(50, 0), at(50 + steps, 0)] { #expect(route.add(place, within: 20) == nil) }
        check(route, steps)
        // The way back can make it long enough.
        #expect((route.lengthThereAndBack != nil) == (steps > 10))
        route.goBack()
        check(route, steps > 10 ? 2 * steps : steps)
    }

    /// So can the rest of a loop.
    @Test func aLoopCanBeginWithAFewSteps() throws {
        // Around a shelter, with a trail to each side.
        let trail = hike(
            "a",
            [
                [at(0, 0), at(15, 0)], [at(15, 0), at(15, 15), at(0, 15), at(0, 0)], [at(0, 0), at(-90, 0)],
                [at(15, 0), at(105, 0)],
            ])
        var route = builder([trail], [at(0, 0), at(15, 0)])
        #expect(!route.isRoute)
        #expect(abs(try #require(route.lengthOfLoop) - 60) < 1)
        route.closeLoop()
        #expect(route.isRoute)
    }

    /// A trail across a closed one, or one that turns off it, is not that trail.
    @Test func aTrailAcrossAClosedOneStaysOpen() {
        let shut = hike("shut", [[at(0, 0), at(400, 0)]], status: .closed)
        let across = hike("across", [[at(100, -200), at(100, 200)], [at(100, 100), at(300, 100), at(400, 8)]])
        let route = builder([across, shut], [at(100, -150), at(100, 150), at(300, 100)])
        #expect(abs(route.length - 550) < 1)
    }

    @Test func saysWhenOnlyAClosedPartJoinsTwoPlaces() {
        let line = [at(0, 0), at(150, 0), at(250, 0), at(400, 0)]
        var route = builder([hike("a", [line, [at(0, 500), at(400, 500)]], closed: [bridge])], [at(50, 0)])
        #expect(route.add(at(350, 0), within: 20) == .noWay(isClosed: true))
        #expect(route.add(at(200, 500), within: 20) == .noWay(isClosed: false))
        #expect(route.add(at(200, 250), within: 20) == .notATrail)
        #expect(route.add(at(50, 0), within: 20) == .here)
        #expect(!route.isRoute)
    }

    @Test func aHikeWithAnUnplacedClosureHasNoRoutes() {
        let shut = hike("shut", [[at(400, 200), at(900, 200)]], status: .partlyClosed, isPlaced: false)
        var route = builder([hike("a", square), shut], [at(0, 200)])
        #expect(route.add(at(700, 200), within: 20) == .unplaced(hike: "Shut"))
        #expect(route.starts(on: shut).isEmpty)
        // One that shares its trail with another hike closes it there too.
        let shared = hike("shared", [middle], status: .rerouted, isPlaced: false)
        var other = RouteBuilder(network: TrailNetwork(hikes: [hike("a", square), shared]))
        #expect(other.add(at(200, 200), within: 20) == .unplaced(hike: "Shared"))
        #expect(other.add(at(100, 0), within: 20) == nil)
        #expect(other.add(at(200, 400), within: 20) == nil)
        #expect(abs(other.length - 700) < 1)
    }

    @Test func aClosedHikeClosesATrailItShares() {
        let shut = hike("shut", [middle], status: .closed)
        var route = RouteBuilder(network: TrailNetwork(hikes: [hike("a", square), shut]))
        #expect(route.add(at(200, 200), within: 20) == .closed([]))
    }

    // MARK: Without the map

    @Test func canBeBuiltFromAList() throws {
        var route = RouteBuilder(
            network: TrailNetwork(hikes: [hike("a", square, closed: [bridge], parking: [at(-60, 200)])]))
        let start = try #require(route.starts(on: route.network.hikes[0]).first)
        #expect(start.kind == .parking(nil))
        #expect(abs(start.distance - 60) < 1)
        route.begin(at: start)
        #expect(route.choices.count == 3)
        let south = try #require(route.choices.first { abs($0.bearing - 180) < 5 })
        #expect(south.end == .closedPart)
        #expect(abs(south.length - 350) < 1)
        route.take(south)
        #expect(route.choices.map(\.isBack).sorted { !$0 && $1 } == [false, true])
        let bridge = try #require(route.choices.first { !$0.isBack })
        #expect(bridge.refusal == .closed([]))
        route.take(bridge)
        #expect(abs(route.length - 350) < 1)
        route.undo()
        let across = try #require(route.choices.first { abs($0.bearing - 90) < 5 })
        #expect(across.end == .junction(3))
        route.take(across)
        let round = try #require(route.choices.first { $0.bearing < 5 || $0.bearing > 355 })
        #expect(round.end == .start)
        route.take(round)
        #expect(self.isLoop(route))
    }

    private func isLoop(_ builder: RouteBuilder) -> Bool { route(builder.line).shape == .loop }

    /// Begun between two junctions, the list still leads back there.
    @Test func theListKnowsAStartBetweenJunctions() throws {
        var route = builder([hike("a", square)], [at(200, 200)])
        #expect(route.choices.count == 2)
        for _ in 0..<2 {
            let on = try #require(route.choices.first { !$0.isBack })
            route.take(on)
        }
        let back = route.choices.filter { $0.end == .start }
        #expect(!back.isEmpty)
    }

    /// A loop has no end and no junction, and this one no parking either.
    @Test func theListBeginsOnALoopToo() throws {
        let round = hike("a", [[at(0, 0), at(300, 0), at(300, 300), at(0, 300), at(0, 0)]])
        var route = RouteBuilder(network: TrailNetwork(hikes: [round]))
        let start = try #require(route.starts(on: round).first)
        #expect(start.kind == .trail)
        route.begin(at: start)
        #expect(route.choices.map(\.end) == [.start, .start])
        route.take(route.choices[0])
        #expect(abs(route.length - 1200) < 2)
        // One that is closed has no place to begin.
        let shut = hike("a", round.lines, status: .closed)
        #expect(RouteBuilder(network: TrailNetwork(hikes: [shut])).starts(on: shut).isEmpty)
    }
}

struct RoutePlanTests {
    private let network = TrailNetwork(hikes: [hike("a", square)])

    /// Out over the bottom, back through the middle.
    private var loop: [Coordinate] {
        [at(0, 200), at(0, 0), at(200, 0), at(400, 0), at(400, 200), at(200, 200), at(0, 200)]
    }

    @Test func fitsWhatWasBuiltOnTheSameTrails() {
        for line in [loop, loop.reversed(), [at(0, 200), at(200, 200), at(0, 200)], [at(30, 200), at(310, 200)]] {
            let plan = network.plan(route(line))
            #expect(plan.isReady)
            #expect(abs(plan.route.length - route(line).length) < 1)
            #expect(plan.hike.route == plan.route)
            #expect(plan.route.shape == route(line).shape)
        }
    }

    /// The climb is that of the way as it is walked, and only of a route that can be.
    @Test func knowsHowMuchARouteClimbs() throws {
        var hill = hike("a", [[at(0, 0), at(400, 0)]])
        hill.heights = TrailHeights(lines: hill.lines, text: heightText([[200, 210, 220, 230, 240]]))
        let there = TrailNetwork(hikes: [hill]).plan(route([at(0, 0), at(400, 0)]))
        let climb = try #require(there.climb)
        #expect(climb.up > 30 && climb.up <= 40 && climb.down == 0)
        let andBack = try #require(TrailNetwork(hikes: [hill]).plan(route([at(0, 0), at(400, 0), at(0, 0)])).climb)
        #expect(abs(andBack.up - andBack.down) < 1 && andBack.up > 25)
        // Not known, or not to be walked.
        #expect(TrailNetwork(hikes: [hike("a", hill.lines)]).plan(route([at(0, 0), at(400, 0)])).climb == nil)
        hill.sections = [.init(kind: .closed, lines: [[at(100, 0), at(200, 0)]])]
        hill.access.status = .partlyClosed
        #expect(TrailNetwork(hikes: [hill]).plan(route([at(0, 0), at(400, 0)])).climb == nil)
    }

    /// The figure eight goes through its middle twice, straight on each time.
    @Test func keepsTheOrderOfARouteThatCrossesItself() {
        let eight = [
            [at(0, 0), at(200, 200)], [at(200, 200), at(400, 400), at(400, 0), at(200, 200)],
            [at(200, 200), at(0, 400), at(0, 0)],
        ]
        let line = [at(0, 0), at(200, 200), at(400, 400), at(400, 0), at(200, 200), at(0, 400), at(0, 0)]
        let plan = TrailNetwork(hikes: [hike("a", eight)]).plan(route(line))
        #expect(plan.isReady)
        #expect(plan.route.line == line)
    }

    /// Three times round, over the same trails in the same direction.
    @Test func keepsARouteThatGoesRoundMoreThanOnce() {
        let plan = network.plan(route(loop + loop.dropFirst() + loop.dropFirst()))
        #expect(plan.isReady)
        #expect(abs(plan.route.length - 3 * route(loop).length) < 1)
    }

    @Test func fitsALineFromAnotherMap() {
        // 8 m to the side, with places 7 m out along the way.
        var shaky: [Coordinate] = []
        for east in stride(from: 0.0, through: 400, by: 6) {
            shaky.append(at(east + (Int(east / 6) % 3 == 0 ? -7 : 2), 200 + (Int(east / 6) % 2 == 0 ? 8 : 1)))
        }
        let plan = network.plan(route(shaky))
        #expect(plan.isReady)
        #expect(abs(plan.route.length - 400) < 15)
    }

    @Test func saysWhatIsNotOnATrail() {
        // Straight across the square, 100 m from any trail.
        let plan = network.plan(route([at(0, 200), at(0, 100), at(400, 100), at(400, 200)]))
        #expect(!plan.isReady)
        #expect(plan.hike.route == nil)
        #expect(abs(plan.unknownLength - 400) < 60)
        #expect(plan.known.count == 2)
        #expect(plan.closed.isEmpty)
        let nowhere = network.plan(route([at(9000, 0), at(9900, 0)]))
        #expect(!nowhere.isReady && nowhere.known.isEmpty)
        #expect(abs(nowhere.unknownLength - 900) < 1)
        #expect(!network.plan(route([])).isReady)
        #expect(!network.plan(route([at(0, 0)])).isReady)
    }

    /// A line across a trail is not on it.
    @Test func aCrossingIsNotATrail() {
        let plan = network.plan(route([at(200, 300), at(200, 100)]))
        #expect(plan.known.isEmpty)
        #expect(abs(plan.unknownLength - 200) < 1)
    }

    @Test func leavesOutTheWayFromTheCar() {
        let plan = network.plan(route([at(-120, 200), at(0, 200), at(400, 200)]))
        #expect(plan.isReady)
        #expect(abs(plan.route.length - 400) < 10)
        #expect(abs(plan.endsLength - 120) < 30)
        #expect(!network.plan(route([at(-400, 200), at(0, 200), at(400, 200)])).isReady)
    }

    // MARK: Closures that come later

    /// The loop was saved before the bridge was closed.
    @Test func aLoopSavedBeforeABridgeClosedIsNotReady() {
        let saved = network.plan(route(loop)).route
        let now = TrailNetwork(hikes: [hike("a", square, closed: [bridge], reasons: ["Bridge out"])])
        let plan = now.plan(saved)
        #expect(!plan.isReady)
        #expect(plan.hike.route == nil)
        #expect(abs(plan.closedLength - 100) < 1)
        #expect(plan.reasons == ["Bridge out"])
        #expect(plan.unknown.isEmpty)
        #expect(plan.known.count == 2)
        #expect(!plan.known.contains { near($0, [[at(152, 0), at(248, 0)]], within: 1) })

        // Changing it begins with what is left before the bridge.
        var builder = RouteBuilder(network: now, changing: plan)
        #expect(abs(builder.length - 350) < 1)
        #expect(builder.add(at(400, 0), within: 20) == nil)
        #expect(!near(builder.line, [[at(160, 0), at(200, 0), at(240, 0)]], within: 5))
        #expect(abs(builder.length - (350 + 150 + 200 + 400 + 200)) < 1)
        #expect(now.plan(route(builder.line)).isReady)
    }

    /// Only a few feet, crossed on the way: the trails on both sides end at the closed one.
    @Test func aClosedFootbridgeIsFoundToo() {
        let lines = [[at(0, 0), at(200, 0)], [at(200, 0), at(204, 0)], [at(204, 0), at(400, 0)]]
        let saved = route([at(0, 0), at(200, 0), at(204, 0), at(400, 0)])
        #expect(TrailNetwork(hikes: [hike("a", lines)]).plan(saved).isReady)
        let plan = TrailNetwork(hikes: [hike("a", lines, closed: [lines[1]])]).plan(saved)
        #expect(!plan.isReady)
        #expect(!plan.closed.isEmpty)
    }

    @Test func aRouteOverAnUnplacedClosureIsNotReady() {
        let now = TrailNetwork(hikes: [hike("a", square, status: .partlyClosed, isPlaced: false)])
        let plan = now.plan(route(loop))
        #expect(!plan.isReady)
        #expect(plan.unplaced == ["A"])
        #expect(plan.hike.route == nil)
        #expect(plan.hike.hasUnplacedClosure)
        #expect(!plan.hike.givesDirections)
        #expect(RouteBuilder(network: now, changing: plan).isEmpty)
    }

    /// It can still be walked, but nobody can say which way leads clear of the closure beside it.
    @Test func anUnplacedClosureBesideTheRouteGivesNoOtherDirections() {
        let beside = hike("beside", [[at(400, 200), at(900, 200)]], status: .partlyClosed, isPlaced: false)
        let plan = TrailNetwork(hikes: [hike("a", square), beside]).plan(route(loop))
        #expect(plan.isReady)
        #expect(plan.hike.hasUnplacedClosure)
    }

    @Test func aClosedPartNearbyIsFollowedToo() {
        let plan = TrailNetwork(hikes: [hike("a", square, closed: [bridge])]).plan(
            route([at(0, 200), at(200, 200), at(400, 200)]))
        #expect(plan.isReady)
        let graph = TrailGraph(hike: plan.hike)
        #expect(graph.hasClosed)
        #expect(!plan.hike.hasUnplacedClosure)
        #expect(abs(graph.length - 2000) < 2)
    }

    @Test func aTrailThatMovedALittleIsStillTheSame() {
        let moved = square.map { $0.map { Coordinate(latitude: $0.latitude + 0.0001, longitude: $0.longitude) } }
        let plan = TrailNetwork(hikes: [hike("a", moved)]).plan(route(loop))
        #expect(plan.isReady)
        #expect(plan.route.line != loop)
        // Gone, it is said.
        let gone = TrailNetwork(hikes: [hike("a", [north, middle])]).plan(route(loop))
        #expect(!gone.isReady)
        #expect(gone.unknownLength > 700)
    }
}

struct RouteStoreTests {
    @Test func savesChangesAndDeletes() throws {
        let store = RouteStore(root: try temporaryFolder().appending(path: "Routes"))
        #expect(store.all().isEmpty)
        var first = route(middle)
        let second = Route(name: "Second", savedAt: 5, line: north)
        try store.save(first)
        try store.save(second)
        #expect(store.all() == [second, first])
        first.name = "New name"
        try store.save(first)
        #expect(store.all().last?.name == "New name")
        try store.delete(second)
        #expect(store.all() == [first])
    }

    /// Cut off while saving, only a file that isn't the route's own can be half written.
    @Test func damagedAndNewerFilesAreLeftAlone() throws {
        let root = try temporaryFolder()
        let store = RouteStore(root: root)
        try store.save(route(middle))
        try Data("{\"version\":1,\"na".utf8).write(to: root.appending(path: "\(UUID().uuidString).json"))
        try Data().write(to: root.appending(path: "\(UUID().uuidString).json"))
        let newer = String(decoding: try JSONEncoder().encode(route(north)), as: UTF8.self)
            .replacing("\"version\":1", with: "\"version\":2")
        try Data(newer.utf8).write(to: root.appending(path: "\(UUID().uuidString).json"))
        #expect(store.all().count == 1)
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path).count == 4)
    }

    /// Such as a copy, or a file that was damaged and put back.
    @Test func aFileThatHoldsAnotherRouteIsLeftAlone() throws {
        let root = try temporaryFolder()
        let store = RouteStore(root: root)
        let (first, second) = (route(middle), route(north))
        try store.save(first)
        try JSONEncoder().encode(first).write(to: root.appending(path: "\(second.id.uuidString).json"))
        #expect(store.all() == [first])
        try store.save(second)
        #expect(Set(store.all()) == [first, second])
        try store.delete(second)
        #expect(store.all() == [first])
    }

    @Test func namesAreShortAndOnOneLine() {
        #expect(Route.clean("  To the\nlake \u{202E}& back\t ") == "To the lake & back")
        #expect(Route.clean(String(repeating: "a", count: 500)).count == Route.longestName)
    }

    @Test func suggestsANameThatIsStillFree() {
        let there = [at(0, 0), at(1000, 0)]
        #expect(Route.suggestedName(for: there, on: "Bell Pathway", not: []) == "Bell Pathway, one way")
        let taken = ["Bell Pathway, one way", "Bell Pathway, one way 2"]
        #expect(Route.suggestedName(for: there, on: "Bell Pathway", not: taken) == "Bell Pathway, one way 3")
        #expect(Route.suggestedName(for: there + [at(0, 0)], on: nil, not: ["Other"]) == "My route")
    }

    /// Changed later, a route keeps the name that the hiker gave it, and only that.
    @Test(arguments: [
        ("Bell Pathway, one way", true), ("Bell Pathway, one way 2", true), ("Bell Pathway, one way 2 b", false),
        ("Bell Pathway, one way home", false), ("Bell Pathway, loop", false), ("Evening walk", false),
    ])
    func knowsItsOwnNames(name: String, isSuggested: Bool) {
        let there = Route(name: name, savedAt: 0, line: [at(0, 0), at(1000, 0)])
        #expect(there.hasSuggestedName(on: "Bell Pathway") == isSuggested)
        #expect(!there.hasSuggestedName(on: "Other"))
    }

    @Test func givesNoTimeForMoreThanADay() {
        func time(_ metres: Double) -> Double? {
            PersonalPace.rule.forecast(for: route([at(0, 0), at(metres, 0)]).length, climb: nil)?.time
        }
        #expect(abs((time(3218.688) ?? 0) - 3600) < 40)
        #expect(time(40_000) == nil)
    }
}

struct RouteFileTests {
    private func read(_ xml: String) throws -> RouteFile.Opened { try RouteFile.read(Data(xml.utf8)) }

    @Test func opensWhatItShares() throws {
        let shared = Route(name: "Bell & <Falls> \"loop\"", savedAt: 1_766_000_000, line: west)
        let opened = try read(RouteFile.string(shared))
        #expect(opened.name == shared.name)
        #expect(opened.line.count == west.count)
        #expect(zip(opened.line, west).allSatisfy { $0.distance(to: $1) < 0.2 })
        #expect(TrailNetwork(hikes: [hike("a", square)]).plan(route(opened.line)).isReady)
    }

    /// The file has a name and a line, and nothing else.
    @Test func sharesNothingAboutTheHiker() {
        let shared = Route(name: "Loop", savedAt: 1_766_000_000, line: [at(0, 0), at(10, 0)])
        #expect(
            RouteFile.string(shared) == """
                <?xml version="1.0" encoding="UTF-8"?>
                <gpx version="1.1" creator="TrailGood" xmlns="http://www.topografix.com/GPX/1/1">
                  <trk>
                    <name>Loop</name>
                    <type>hiking</type>
                    <trkseg>
                      <trkpt lat="45.000000" lon="-83.500000"></trkpt>
                      <trkpt lat="45.000000" lon="-83.499873"></trkpt>
                    </trkseg>
                  </trk>
                </gpx>

                """)
    }

    @Test func readsOtherApps() throws {
        let track = """
            <?xml version='1.0'?><g:gpx xmlns:g="http://www.topografix.com/GPX/1/1" version="1.1">
            <g:wpt lat="1" lon="1"><g:name>Not this</g:name></g:wpt>
            <g:rte><g:name>Nor this</g:name><g:rtept lat="45" lon="-83"/><g:rtept lat="46" lon="-83"/></g:rte>
            <g:trk><g:name><![CDATA[Short]]></g:name><g:trkseg><g:trkpt lat="45" lon="-83"/><g:trkpt lat="45.001" lon="-83"/></g:trkseg></g:trk>
            <g:trk><g:name>Long &amp; far</g:name><g:trkseg><g:trkpt lat="45" lon="-83"><g:ele>1</g:ele><g:time>2025-01-01T00:00:00Z</g:time></g:trkpt></g:trkseg>
            <g:trkseg/><g:trkseg><g:trkpt lat="45.0002" lon="-83"/><g:trkpt lat="45.01" lon="-83"/></g:trkseg></g:trk></g:gpx>
            """
        let opened = try read(track)
        #expect(opened.name == "Long & far")
        #expect(opened.line.count == 3)
        #expect(opened.hasMore)
        #expect(
            try read("<gpx><rte><rtept lat='45' lon='-83'/><rtept lat='45.1' lon='-83'/></rte></gpx>").line.count == 2)
    }

    @Test(arguments: [
        "", "not xml", "<html></html>", "<gpx><trk><trkseg>",
        "<gpx><trk><trkseg><trkpt lat='x' lon='1'/></trkseg></trk></gpx>",
        "<gpx><trk><trkseg><trkpt lat='nan' lon='1'/></trkseg></trk></gpx>",
        "<gpx><trk><trkseg><trkpt lat='1e300' lon='1'/></trkseg></trk></gpx>",
        "<!DOCTYPE gpx [<!ENTITY a 'aaaa'><!ENTITY b '&a;&a;'>]><gpx><trk><name>&b;</name></trk></gpx>",
        "<!DOCTYPE gpx SYSTEM 'file:///etc/passwd'><gpx/>",
        String(repeating: "<gpx>", count: 5000),
    ]) func refusesWhatIsNotGPX(_ xml: String) {
        #expect(throws: RouteFile.Problem.unreadable) { try read(xml) }
    }

    /// Nobody walked the gap, or the sender left it out, so no line is drawn over it.
    @Test func keepsAGapInATrack() throws {
        let track = """
            <gpx><trk><name>Two parts</name>
            <trkseg><trkpt lat="45" lon="-83"/><trkpt lat="45.002" lon="-83"/></trkseg>
            <trkseg><trkpt lat="45.004" lon="-83"/><trkpt lat="45.009" lon="-83"/></trkseg>
            </trk></gpx>
            """
        let opened = try read(track)
        #expect(opened.name == "Two parts")
        #expect(opened.line == [.init(latitude: 45.004, longitude: -83), .init(latitude: 45.009, longitude: -83)])
        #expect(opened.hasMore)
    }

    @Test func refusesAnotherEncoding() {
        let xml = "<?xml version='1.0' encoding='UTF-16'?><!DOCTYPE gpx [<!ENTITY a 'b'>]><gpx/>"
        #expect(throws: RouteFile.Problem.unreadable) { try RouteFile.read(xml.data(using: .utf16)!) }
    }

    @Test func refusesTooMuch() throws {
        #expect(throws: RouteFile.Problem.tooLarge) { try RouteFile.read(Data(count: RouteFile.largest + 1)) }
        let many = String(repeating: "<trkpt lat='45' lon='-83'/>", count: RouteFile.mostPoints + 1)
        #expect(throws: RouteFile.Problem.tooLarge) { try read("<gpx><trk><trkseg>\(many)</trkseg></trk></gpx>") }
        #expect(throws: RouteFile.Problem.tooLarge) {
            try read("<gpx><trk><trkseg><trkpt lat='45' lon='-83'/><trkpt lat='10' lon='20'/></trkseg></trk></gpx>")
        }
        let url = try temporaryFolder().appending(path: "big.gpx")
        try Data(count: RouteFile.largest + 5).write(to: url)
        #expect(throws: RouteFile.Problem.tooLarge) { try RouteFile.open(url) }
        #expect(throws: RouteFile.Problem.unreadable) { try RouteFile.open(url.appending(path: "none")) }
    }

    @Test func saysWhenThereIsNoLine() {
        #expect(throws: RouteFile.Problem.noLine) { try read("<gpx><wpt lat='1' lon='1'/></gpx>") }
        #expect(throws: RouteFile.Problem.noLine) {
            try read("<gpx><trk><trkseg><trkpt lat='45' lon='-83'/><trkpt lat='45' lon='-83'/></trkseg></trk></gpx>")
        }
    }
}
