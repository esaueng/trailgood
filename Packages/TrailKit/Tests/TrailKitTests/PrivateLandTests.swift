import Testing

@testable import TrailKit

private let why = "No record that we use shows all of this land as public"

private func trail(_ id: String, _ lines: [[Coordinate]], _ why: String? = nil) -> Hike {
    var hike = testHike(lines)
    (hike.id, hike.name, hike.mayBePrivate) = (id, "Trail \(id)", why)
    return hike
}

struct PrivateLandTests {
    /// One trail to the east, and one that goes on from its end over land that may be private, and has a branch there.
    private let network = TrailNetwork(hikes: [
        trail("a", [[at(0, 0), at(200, 0), at(400, 0)]]),
        trail("b", [[at(400, 0), at(500, 0), at(600, 0), at(800, 0)], [at(600, 0), at(600, 300)]], why),
    ])

    private func plan(_ places: [Coordinate], _ network: TrailNetwork? = nil) throws -> RoutePlan {
        let network = network ?? self.network
        var builder = RouteBuilder(network: network)
        for place in places { #expect(builder.add(place, within: 5) == nil) }
        let plan = network.plan(Route(name: "Mine", savedAt: 0, line: builder.line))
        #expect(plan.isReady)
        return plan
    }

    @Test func aHikeIsOneOrTheOther() {
        let line = [[at(0, 0), at(200, 0)]]
        let known = trail("a", line).byLand(line)
        #expect(known.rest == line && known.mayBePrivate.isEmpty)
        let doubted = trail("b", line, why).byLand(line)
        #expect(doubted.rest.isEmpty && doubted.mayBePrivate == line)
    }

    @Test func aRouteIsPartedWhereTheLandChanges() throws {
        let route = try plan([at(100, 0), at(700, 0)])
        #expect(route.hike.mayBePrivate == why)
        let line = route.route.line
        for line in [line, line.reversed()] {
            let parts = route.hike.byLand([line])
            #expect(parts.rest.count == 1 && parts.mayBePrivate.count == 1)
            #expect(abs(Route.length(of: parts.rest[0]) - 300) < 2)
            #expect(abs(Route.length(of: parts.mayBePrivate[0]) - 300) < 2)
        }
        #expect(route.onPrivateLand.count == 1 && route.mayBePrivate.map(\.id) == ["b"])
        #expect(abs(Route.length(of: route.onPrivateLand[0]) - 300) < 2)
        // The trails around it: the first one, and the three pieces of the other.
        let around = route.hike.byLand(route.hike.lines)
        #expect(abs(around.rest.reduce(0) { $0 + Route.length(of: $1) } - 400) < 2)
        #expect(abs(around.mayBePrivate.reduce(0) { $0 + Route.length(of: $1) } - 700) < 2)
    }

    /// None of its points is one of the trail.
    @Test func aRouteWithinOneStraightPieceIsFound() throws {
        let long = TrailNetwork(hikes: [
            trail("a", [[at(0, 0), at(400, 0)]], why), trail("c", [[at(0, 50), at(400, 50)]]),
        ])
        for places in [[at(100, 0), at(300, 0)], [at(100, 0), at(300, 0), at(200, 0)]] {
            let route = try plan(places, long)
            #expect(route.hike.mayBePrivate == why)
            #expect(route.hike.byLand([route.route.line]).rest.isEmpty)
        }
        let beside = try plan([at(100, 50), at(300, 50)], long)
        #expect(beside.hike.mayBePrivate == nil)
        #expect(beside.hike.byLand([beside.route.line]).mayBePrivate.isEmpty)
    }

    /// Both have the point where they cross, and neither ends there.
    @Test func aTrailThatOnlyCrossesItIsNotOnThatLand() throws {
        let cross = TrailNetwork(hikes: [
            trail("a", [[at(-200, 0), at(0, 0), at(200, 0)]], why), trail("b", [[at(0, -200), at(0, 0), at(0, 200)]]),
        ])
        let route = try plan([at(0, -150), at(0, 150)], cross)
        #expect(route.hike.mayBePrivate == nil)
        #expect(route.hike.byLand([route.route.line]).mayBePrivate.isEmpty)
        let around = route.hike.byLand(route.hike.lines)
        for lines in [around.rest, around.mayBePrivate] {
            #expect(abs(lines.reduce(0) { $0 + Route.length(of: $1) } - 400) < 2)
        }
    }

    /// At a shallow angle the first piece of the other one is still close beside it.
    @Test func aTrailThatCrossesItAtAShallowAngleIsNotOnThatLand() throws {
        let cross = TrailNetwork(hikes: [
            trail("a", [[at(-400, 0), at(0, 0), at(400, 0)]], why),
            trail("b", [[at(-200, -40), at(0, 0), at(100, 3), at(200, 40)]]),
        ])
        let route = try plan([at(-150, -30), at(150, 21.5)], cross)
        #expect(route.along.map(\.id) == ["b"] && route.hike.mayBePrivate == nil)
        #expect(route.hike.byLand([route.route.line]).mayBePrivate.isEmpty)
    }

    /// A trail without the mark has a point where the route ends, in the middle of a straight piece of the one with it.
    @Test func aRouteThatEndsWhereAnotherTrailCrossesIsFound() throws {
        let cross = TrailNetwork(hikes: [
            trail("a", [[at(-400, 0), at(400, 0)]], why), trail("b", [[at(0, -200), at(0, 0), at(0, 200)]]),
        ])
        let route = try plan([at(-200, 0), at(0, 0)], cross)
        #expect(route.along.map(\.id) == ["a"])
        for line in [route.route.line, [at(-200, 0), at(0, 0)], [at(0, 0), at(-200, 0)]] {
            let parts = route.hike.byLand([line])
            #expect(parts.rest.isEmpty && parts.mayBePrivate == [line])
        }
    }

    /// It is so close that the rounding of a file could make it the same.
    @Test func theTrailThatIsCloserCounts() {
        let marked = [at(0, 0), at(300, 0)]
        let beside = [at(100, 30), at(100, 0.05), at(200, 0.05), at(200, 30)]
        let land = PrivateLand([marked], others: [beside])
        #expect(land.split(beside).mayBePrivate.isEmpty)
        for line in [marked, [at(100, 0), at(200, 0)], [at(120, 0.01), at(180, 0.01)]] {
            #expect(land.split(line).mayBePrivate == [line])
        }
        // With no such trail beside it, it is the rounding.
        #expect(PrivateLand([marked], others: []).split([at(100, 0.05), at(200, 0.05)]).rest.isEmpty)
    }

    /// It lies on the marked one, and ends 8 cm before that turns.
    @Test func aTrailThatEndsJustBeforeItCountsLess() {
        let marked = [at(0, 0), at(80, 0), at(80, 50)]
        let short = [at(0, 0), at(79.92, 0)]
        let land = PrivateLand([marked], others: [short])
        #expect(land.split(marked).mayBePrivate == [marked])
        #expect(land.split(marked.reversed()).mayBePrivate == [marked.reversed()])
        #expect(land.split(short).mayBePrivate.isEmpty)
    }

    /// The squares of the map begin at whole two thousandths of a degree.
    @Test func aLineInTheNextSquareIsFound() {
        let piece = [
            Coordinate(latitude: 45, longitude: -84.0000011), Coordinate(latitude: 45.004, longitude: -84.0000011),
        ]
        let line = [
            Coordinate(latitude: 45.001, longitude: -83.99999995),
            Coordinate(latitude: 45.003, longitude: -83.99999995),
        ]
        #expect(PrivateLand([piece], others: []).split(line).mayBePrivate == [line])
    }

    /// What the edges say and what the points say is the same, wherever a route begins and ends.
    @Test func bothWaysToPartALineAgree() throws {
        for start in stride(from: 10.0, to: 780, by: 70) {
            for end in stride(from: 45.0, to: 780, by: 90) where abs(start - end) > 5 {
                let route = try plan([at(start, 0), at(end, 0)])
                let parts = route.hike.byLand([route.route.line]).mayBePrivate
                #expect(parts.count == route.onPrivateLand.count)
                #expect(
                    abs(Route.length(of: parts.flatMap(\.self)) - Route.length(of: route.onPrivateLand.flatMap(\.self)))
                        < 0.5)
            }
        }
    }

    @Test func theRouteThatIsDrawnIsPartedToo() {
        var builder = RouteBuilder(network: network)
        for place in [at(100, 0), at(700, 0), at(300, 0)] { #expect(builder.add(place, within: 5) == nil) }
        #expect(builder.onPrivateLand.count == 1)
        #expect(abs(Route.length(of: builder.onPrivateLand.flatMap(\.self)) - 600) < 2)
        builder.undo()
        builder.undo()
        #expect(builder.onPrivateLand.isEmpty)
    }

    @Test func aRouteBesideItSaysNothing() throws {
        let route = try plan([at(50, 0), at(350, 0)])
        #expect(route.hike.mayBePrivate == nil && route.onPrivateLand.isEmpty)
        #expect(route.hike.byLand([route.route.line]).mayBePrivate.isEmpty)
        // It is still drawn that way next to the route.
        #expect(!route.hike.byLand(route.hike.lines).mayBePrivate.isEmpty)
    }

    /// The data has no doubt about the other one.
    @Test func aTrailThatIsAlsoAnotherOnesIsNotInDoubt() throws {
        let line = [at(0, 0), at(200, 0), at(400, 0)]
        let both = TrailNetwork(hikes: [trail("a", [line]), trail("b", [line], why)])
        let route = try plan([at(0, 0), at(400, 0)], both)
        #expect(route.along.count == 2 && route.hike.mayBePrivate == nil)
    }

    @Test func whatIsWalkedDuringAHikeIsPartedToo() throws {
        let route = try plan([at(0, 0), at(800, 0)])
        let course = try #require(route.hike.course)
        let ahead = route.hike.byLand([course.part(from: 150, to: 800)])
        #expect(abs(Route.length(of: ahead.rest[0]) - 250) < 2)
        #expect(abs(Route.length(of: ahead.mayBePrivate[0]) - 400) < 2)
        let last = route.hike.byLand([course.part(from: 550, to: 800)])
        #expect(last.rest.isEmpty && last.mayBePrivate.count == 1)
    }

    @Test func theListAndTheRegionSayWhy() async throws {
        let made = try MadeUpEdition.make { $0.land = ["a": why, "b": ""] }
        let edition = try Edition(AppIndex(signed: made.index, keys: [MadeUpEdition.key]), in: Phone(made).store)
        try edition.check()
        // `null`, and not there at all, as in every file from before.
        for (id, land) in [("a", why), ("b", nil), ("c", nil)] {
            #expect(edition.outline(id)?.mayBePrivate == land)
            #expect(try #require(await edition.hike(id)).mayBePrivate == land)
        }
    }
}
