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
        // The trails around it: the first one, and the three pieces of the other.
        let around = route.hike.byLand(route.hike.lines)
        #expect(abs(around.rest.reduce(0) { $0 + Route.length(of: $1) } - 400) < 2)
        #expect(abs(around.mayBePrivate.reduce(0) { $0 + Route.length(of: $1) } - 700) < 2)
    }

    @Test func aRouteBesideItSaysNothing() throws {
        let route = try plan([at(50, 0), at(350, 0)])
        #expect(route.hike.mayBePrivate == nil)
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
