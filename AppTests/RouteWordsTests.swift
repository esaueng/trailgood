import Foundation
import Testing
import WaterKit

@testable import TrailKit

// MadeGood has one of its own.
private typealias Route = TrailKit.Route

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

/// A route from a hike of the hiker's own, where it goes over no trail we know.
struct OwnWayWordsTests {
    private func plain(_ text: String?) -> String? { text?.replacing("\u{00A0}", with: " ") }

    private static let trail = (0...10).map { Coordinate(latitude: 45 + Double($0) * 0.002, longitude: -83.5) }
    /// Half a mile over a field, from the end of the trail.
    private static let field = (1...10).map { Coordinate(latitude: 45.02, longitude: -83.5 + Double($0) * 0.00102) }

    private func network(closed: [[Coordinate]] = [], asOf: Date? = .now) -> TrailNetwork {
        var hike = Hike(
            id: "test", name: "Test", place: "Alpena", shape: .oneWay, trailMiles: 1.4,
            access: .init(
                status: closed.isEmpty ? (asOf == nil ? .unknown : .noClosureListed) : .partlyClosed, closedMiles: 0,
                notes: [], season: []), parking: [], sources: [], confidence: .unverified, issues: [],
            lines: [Self.trail])
        hike.access.asOf = asOf
        hike.access.isPlaced = true
        hike.sections = closed.isEmpty ? [] : [.init(kind: .closed, lines: closed)]
        return TrailNetwork(hikes: [hike])
    }

    private func route(_ line: [Coordinate]) -> Route { Route(name: "Mine", savedAt: 0, line: line, walkedOn: UUID()) }

    @Test func aRouteOnNoTrailSaysSo() {
        let plan = TrailNetwork(hikes: []).plan(route(Self.field))
        #expect(plan.isReady && plan.trailsLine == "Your own way" && plan.kindLine == "One way")
        #expect(
            OwnWayText(plan)?.text.hasPrefix("This route isn’t on a trail we know, so it follows the way you walked.")
                == true)
        let notice = NoticeText(plan)
        #expect(notice.title == "Closures unknown" && notice.mark == "?" && !notice.asksFirst)
        #expect(notice.text == "None of our sources reports closures where this route goes. Posted signs come first.")
    }

    @Test func aRoutePartlyOnATrailSaysHowMuchIsnt() {
        Units.$inTest.withValue(UnitsTests.miles) {
            let plan = network().plan(route(Self.trail + Self.field))
            #expect(plan.isReady && plan.trailsLine == "On one trail and your own way")
            #expect(plain(OwnWayText(plan)?.text)?.hasPrefix("0.5 mi of it isn’t on a trail we know, so there") == true)
            // No closure is listed for the trail, but nobody says that of the rest.
            let notice = NoticeText(plan)
            #expect(
                notice.title == "Closures unknown" && notice.text.contains("where this route is on no trail we know"))
            #expect(OwnWayText(network().plan(route(Self.trail))) == nil)
            #expect(NoticeText(network().plan(route(Self.trail))).title == "No closure listed")
        }
    }

    /// Closures that are old are still said, and asked about before the hike.
    @Test func oldClosuresOfItsTrailsAreSaid() {
        let plan = network(asOf: .now.addingTimeInterval(-90 * 86_400)).plan(route(Self.trail + Self.field))
        let notice = NoticeText(plan)
        #expect(notice.asksFirst && notice.text.contains("were last read on"))
    }

    /// Such a route can't be drawn around it.
    @Test func aClosedPartOnItIsNotToBeDrawnAround() {
        let part = [Coordinate(latitude: 45.006, longitude: -83.5), Coordinate(latitude: 45.01, longitude: -83.5)]
        let plan = network(closed: [part]).plan(route(Self.trail + Self.field))
        let notice = NoticeText(plan)
        #expect(!plan.isReady && notice.title == "Closed part on this route")
        #expect(notice.text.contains("you can’t follow this route now") && !notice.text.contains("Change the route"))
        let drawn = network(closed: [part]).plan(route(Self.trail))
        #expect(NoticeText(drawn).text.contains("Change the route"))
    }

    /// Nobody may take it for a way of their own where nothing is closed.
    @Test func whereTheTrailsCannotBeReadItSaysSo() {
        let plan = RoutePlan(unread: route(Self.trail))
        let notice = NoticeText(plan)
        #expect(!plan.isReady && notice.title == "Can’t check this route" && notice.mark == "!")
        #expect(notice.text.contains("we don’t know what is closed there and can’t lead you along it"))
        #expect(plan.trailsLine == nil && OwnWayText(plan) == nil && plan.time(for: .rule) == nil)
    }

    /// Next to the trail it is the trail that they left, and on their own way it is their route.
    @Test func offTheirOwnWayItSpeaksOfTheirRoute() {
        let plan = network().plan(route(Self.trail + Self.field))
        func band(_ places: [(Double, Double)]) -> BandText {
            var tracker = HikeTracker(graph: TrailGraph(hike: plan.hike), startedAt: 0, course: plan.hike.course)
            var time = 0.0
            for (from, to) in zip(places, places.dropFirst()) {
                for step in 1...100 {
                    let share = Double(step) / 100
                    time += 5
                    tracker.ingest(
                        GPSFix(
                            t: time, latitude: from.0 + (to.0 - from.0) * share,
                            longitude: from.1 + (to.1 - from.1) * share, horizontalAccuracy: 5, speed: 1))
                }
            }
            return Units.$inTest.withValue(UnitsTests.miles) {
                BandText(Guidance(tracker, on: plan.hike, facing: 0, wantsWayBack: false, walksOn: false), nil)
            }
        }
        #expect(band([(45, -83.5), (45.01, -83.5)]).title == "On your route")
        let field = band([(45.018, -83.5), (45.02, -83.5), (45.02, -83.495), (45.0215, -83.495)])
        #expect(field.title == "Off your route")
        #expect(plain(field.line)?.hasPrefix("Your route is 550 ft behind you.") == true, "\(field.line ?? "")")
        let trail = band([(45, -83.5), (45.01, -83.5), (45.01, -83.502)])
        #expect(trail.title == "Off the trail" && trail.line?.hasPrefix("The trail is ") == true)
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
