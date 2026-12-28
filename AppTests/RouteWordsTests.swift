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

struct LandWordsTests {
    private static let why = "No record that we use shows all of this land as public"
    private static let trail = (0...20).map { Coordinate(latitude: 45 + Double($0) * 0.002, longitude: -83.5) }

    private func hike(_ name: String, _ line: ArraySlice<Coordinate>, _ why: String?) -> Hike {
        var hike = Hike(
            id: name, name: name, place: "Presque Isle", shape: .oneWay, trailMiles: 1,
            access: .init(status: .unknown, closedMiles: 0, notes: [], season: []), parking: [], sources: [],
            confidence: .unverified, issues: [], lines: [Array(line)])
        hike.mayBePrivate = why
        return hike
    }

    @Test func aTrailSaysWhyInTheWordsOfTheData() {
        #expect(
            LandText(hike("Test", Self.trail[...], Self.why))?.text
                == "\(Self.why). Follow the signs there. On the map its line has dots.")
        // What ends with a quote gets no second period.
        let quoted = LandText(hike("Test", Self.trail[...], "It says \u{22}for members\u{22}"))?.text
        #expect(quoted?.hasPrefix("It says \u{22}for members\u{22} Follow") == true)
    }

    /// Nobody may read it as public either.
    @Test func withoutADoubtNothingIsSaidAboutTheLand() {
        #expect(LandText(hike("Test", Self.trail[...], nil)) == nil)
    }

    @Test func aRouteNamesTheTrailsAndSaysADoubtOnce() {
        let hikes = [
            hike("Road Walk", Self.trail[0...4], nil), hike("Paths near Test", Self.trail[4...12], Self.why),
            hike("Paths at Test", Self.trail[12...20], Self.why),
        ]
        let network = TrailNetwork(hikes: hikes)
        let all = network.plan(Route(name: "Mine", savedAt: 0, line: Self.trail))
        #expect(all.isReady)
        let text = LandText(all)?.text ?? ""
        #expect(text.components(separatedBy: Self.why).count == 2)
        #expect(text.contains("Paths near Test") && text.contains("Paths at Test") && !text.contains("Road Walk"))
        #expect(LandText(network.plan(Route(name: "Mine", savedAt: 0, line: Array(Self.trail[0...4])))) == nil)
    }

    /// Of one of the two on the same trail the data has no doubt, so there are no dots there.
    @Test func aRouteGivesNoReasonOfATrailWithoutDots() {
        let network = TrailNetwork(hikes: [
            hike("Shared Path", Self.trail[0...8], "It belongs to a club"), hike("Town Trail", Self.trail[0...8], nil),
            hike("Paths at Test", Self.trail[8...20], Self.why),
        ])
        let plan = network.plan(Route(name: "Mine", savedAt: 0, line: Self.trail))
        #expect(plan.isReady && plan.along.count == 3)
        #expect(
            LandText(plan)?.text
                == "Paths at Test: \(Self.why). Follow the signs there. On the map that part of the line has dots.")
    }
}
