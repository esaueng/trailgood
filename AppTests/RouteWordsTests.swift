import Foundation
import Testing

@testable import TrailKit

struct RouteWordsTests {
    private func plain(_ text: String) -> String { text.replacing("\u{00A0}", with: " ") }

    private static let trail = (0...20).map { Coordinate(latitude: 45 + Double($0) * 0.002, longitude: -83.5) }

    /// 4.4 km of trail, and a route over the first part of it.
    private func plan(_ line: [Coordinate]) -> RoutePlan {
        let hike = Hike(
            id: "test", name: "Test", place: "Alpena", shape: .oneWay, trailMiles: 2.8,
            access: .init(status: .unknown, closedMiles: 0, notes: [], season: []), parking: [], sources: [],
            confidence: .unverified, issues: [], lines: [Self.trail])
        return TrailNetwork(hikes: [hike]).plan(Route(name: "Mine", savedAt: 0, line: line))
    }

    @Test func aRowSaysItAsATrailDoes() {
        let there = Array(Self.trail.prefix(15))
        Units.$inTest.withValue(UnitsTests.miles) {
            let route = plan(there + there.dropLast().reversed())
            #expect(route.isReady && route.climb == nil)
            #expect(plain(route.lengthLine(for: .rule)).wholeMatch(of: /About .+ hours? · 3\.9 mi/) != nil)
            // Nobody knows how much it climbs, so nothing is said about it.
            #expect(route.kindLine == "There and back")
            #expect(route.trailsLine == "On one trail")
        }
    }

    @Test func aRouteThatLeavesTheTrailsHasNoTime() {
        Units.$inTest.withValue(UnitsTests.miles) {
            let away = Coordinate(latitude: 45.028, longitude: -83.46)
            let route = plan(Array(Self.trail.prefix(15)) + [away])
            #expect(!route.isReady && route.time(for: .rule) == nil)
            #expect(!route.lengthLine(for: .rule).contains("About"))
        }
    }

    @Test func aClimbIsInTheUnitsOfTheHiker() {
        let climb = Climb(up: 134, down: 134)
        Units.$inTest.withValue(UnitsTests.miles) { #expect(plain(climb.text) == "440 ft up") }
        Units.$inTest.withValue(UnitsTests.kilometers) { #expect(plain(climb.text) == "135 m up") }
        #expect(Climb(up: 5, down: 5).text == "hardly any climb")
    }

    @Test func aClosedPartSaysWhyAndIsMarked() {
        let closed = RefusalText(.closed(["Bridge out"]))
        #expect(closed.isClosed && closed.text.contains("Bridge out"))
        #expect(!RefusalText(.notATrail).isClosed && !RefusalText(.noWay(isClosed: false)).isClosed)
    }
}
