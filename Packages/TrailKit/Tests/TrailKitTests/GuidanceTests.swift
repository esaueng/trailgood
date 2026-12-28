import Foundation
import Testing
import WaterKit

@testable import TrailKit

struct GuidanceTests {
    /// 1 km of trail running east, with parking at its west end.
    private static func hike(closed: [[Coordinate]] = [], status: Hike.Access.Status = .noClosureListed) -> Hike {
        var hike = testHike()
        hike.parking = [Hike.Parking(name: nil, coordinate: at(-10, 20))]
        hike.access.status = status
        hike.access.isPlaced = true
        hike.sections = closed.isEmpty ? [] : [Hike.Section(kind: .closed, lines: closed)]
        return hike
    }

    /// Walks from place to place at 1 m/s, a fix a second.
    private static func walk(_ hike: Hike, _ places: [(Double, Double)]) -> HikeTracker {
        var tracker = HikeTracker(graph: TrailGraph(hike: hike), startedAt: 0, course: hike.course)
        var t = 0.0
        for (from, to) in zip(places, places.dropFirst()) {
            let length = hypot(to.0 - from.0, to.1 - from.1)
            for step in 0..<Int(length) {
                let share = Double(step) / length
                tracker.ingest(fix(t, from.0 + share * (to.0 - from.0), from.1 + share * (to.1 - from.1), speed: 1))
                t += 1
            }
        }
        return tracker
    }

    private static func guide(
        _ tracker: HikeTracker, _ hike: Hike = hike(), facing: Double? = nil, wantsWayBack: Bool = false,
        walksOn: Bool = false
    ) -> Guidance {
        Guidance(tracker, on: hike, facing: facing, wantsWayBack: wantsWayBack, walksOn: walksOn)
    }

    /// The screen follows at once, though "You're back" waits until it is sure that they have been away.
    @Test func leavingTheStartShowsAtOnce() {
        #expect(!Self.guide(Self.walk(Self.hike(), [(0, 0), (58, 0)])).offersWayBack)
        var tracker = Self.walk(Self.hike(), [(0, 0), (64, 0)])
        #expect(Self.guide(tracker).offersWayBack && !tracker.hasLeftStart)
        // One bad fix, and then right again.
        tracker = Self.walk(Self.hike(), [(0, 0), (40, 0)])
        tracker.ingest(fix(41, 75, 0, accuracy: 25, speed: 1))
        #expect(Self.guide(tracker).offersWayBack)
        #expect(tracker.ingest(fix(42, 42, 0, accuracy: 25, speed: 1)) == [])
        #expect(!Self.guide(tracker).offersWayBack)
    }

    @Test func leadsBackTheWayTheHikerCame() throws {
        let tracker = Self.walk(Self.hike(), [(0, 0), (500, 0)])
        let onTrail = Self.guide(tracker)
        #expect(onTrail.now == .onTrail)
        #expect(onTrail.offersWayBack && !onTrail.showsWayBack && onTrail.isParkingAtStart)
        #expect(abs(abs(try #require(onTrail.turnBack)) - 180) < 1)
        #expect(abs(try #require(onTrail.wayBack).length - 499) < 1)

        // East is where the hiker came to, so the way back is behind them, or straight on once they turn round.
        for (facing, expected) in [(90.0, 180.0), (270, 0), (0, -90)] {
            let back = Self.guide(tracker, facing: facing, wantsWayBack: true)
            guard case .wayBack(let bearing, let turn?) = back.now else {
                Issue.record("\(back.now)")
                continue
            }
            #expect(abs(bearing - 270) < 1)
            #expect(abs(abs(turn) - abs(expected)) < 1 && (abs(expected) != 90 || turn < 0))
            #expect(back.showsWayBack)
        }
        guard case .wayBack(_, turn: nil) = Self.guide(tracker, wantsWayBack: true).now else {
            Issue.record("A turn without knowing where the hiker faces")
            return
        }
    }

    @Test func saysBackUntilTheHikerWalksOn() {
        let back = Self.walk(Self.hike(), [(0, 0), (300, 0), (0, 0)])
        #expect(Self.guide(back, wantsWayBack: true).now == .back)
        #expect(!Self.guide(back, wantsWayBack: true).showsWayBack)
        #expect(Self.guide(back, walksOn: true).now == .onTrail)
        #expect(!Self.guide(back, walksOn: true).offersWayBack)
        // The car is 50 m from the trail.
        let car = Self.walk(Self.hike(), [(0, 0), (300, 0), (0, 0), (0, 51)])
        #expect(car.status == .offTrail)
        #expect(Self.guide(car).now == .back)
        guard case .offTrail(.toward) = Self.guide(car, walksOn: true).now else {
            Issue.record("Says nothing about leaving the trail")
            return
        }
    }

    @Test func pointsBackToTheTrail() throws {
        let off = Self.walk(Self.hike(), [(0, 0), (500, 0), (500, 80)])
        // It is south of the hiker, who still walks north.
        for (facing, expected) in [(0.0, 180.0), (90, 90), (270, -90), (180, 0)] {
            guard case .offTrail(.toward(let trail, false)) = Self.guide(off, facing: facing).now else {
                Issue.record("No direction")
                continue
            }
            #expect(abs(trail.distance - 79) < 1)
            let turn = try #require(trail.turn)
            #expect(abs(abs(turn) - abs(expected)) < 1)
            #expect(expected == 180 || abs(turn - expected) < 1)
        }
        // The way back stays, and has the way to the trail in it.
        #expect(abs(try #require(Self.guide(off).wayBack).length - 579) < 2)
        #expect(Self.guide(off, wantsWayBack: true).showsWayBack)
    }

    @Test func turnsAroundBeforeAClosedPart() {
        let hike = Self.hike(closed: [[at(600, 0), at(700, 0)]], status: .partlyClosed)
        let near = Self.guide(Self.walk(hike, [(0, 0), (560, 0)]), hike)
        guard case .closedAhead(let distance, turnsAround: true) = near.now else {
            Issue.record("\(near.now)")
            return
        }
        #expect(abs(distance - 41) < 1)
        #expect(near.showsWayBack && near.closedNearby == nil)

        // Walking away from it, it is only near.
        let away = Self.guide(Self.walk(hike, [(0, 0), (580, 0), (560, 0)]), hike)
        #expect(away.now == .onTrail)
        #expect(away.closedNearby.map { abs($0.bearing - 90) < 1 } == true)

        // Never past the trail's own closed part, and no way back from it.
        let onClosed = Self.guide(Self.walk(hike, [(0, 0), (650, 0)]), hike, wantsWayBack: true)
        #expect(onClosed.now == .onClosed)
        #expect(onClosed.wayBack == nil && !onClosed.showsWayBack && !onClosed.offersWayBack)
    }

    @Test func givesNoDirectionWhenNobodyKnowsWhereItIsClosed() {
        var hike = Self.hike(status: .partlyClosed)
        hike.access.isPlaced = false
        let onTrail = Self.guide(Self.walk(hike, [(0, 0), (500, 0)]), hike, wantsWayBack: true)
        #expect(onTrail.now == .onTrail)
        #expect(onTrail.wayBack == nil && onTrail.hasClosedPart)
        guard case .offTrail(.unplacedClosure) = Self.guide(Self.walk(hike, [(0, 0), (500, 0), (500, 80)]), hike).now
        else {
            Issue.record("A direction that could lead over the closed part")
            return
        }
    }

    @Test func aTrailThatIsAllClosedIsLedBackToOnlyWhenAsked() {
        let hike = Self.hike(closed: [[at(0, 0), at(1000, 0)]], status: .closed)
        let onTrail = Self.walk(hike, [(0, 0), (500, 0)])
        #expect(Self.guide(onTrail, hike).now == .allClosed)
        #expect(Self.guide(onTrail, hike).offersWayBack)
        guard case .wayBack = Self.guide(onTrail, hike, wantsWayBack: true).now else {
            Issue.record("No way back")
            return
        }
        let off = Self.walk(hike, [(0, 0), (500, 0), (500, 80)])
        #expect(Self.guide(off, hike).now == .offTrail(.closed))
        guard case .offTrail(.toward) = Self.guide(off, hike, wantsWayBack: true).now else {
            Issue.record("No way back")
            return
        }
    }

    @Test func aPausedHikeSaysOnlyThat() {
        var tracker = Self.walk(Self.hike(), [(0, 0), (500, 0), (500, 80)])
        tracker.pause(at: 600)
        #expect(Self.guide(tracker, wantsWayBack: true).now == .paused)
        tracker.goOn(at: 700)
        #expect(Self.guide(tracker).now == .finding)
    }

    @Test func showsNoWayBackThatMayBeOutOfDate() {
        var tracker = Self.walk(Self.hike(), [(0, 0), (500, 0)])
        tracker.pause(at: 500)
        let paused = Self.guide(tracker, wantsWayBack: true)
        #expect(paused.now == .paused && !paused.showsWayBack && paused.wayBack != nil)
        tracker.goOn(at: 900)
        let finding = Self.guide(tracker, wantsWayBack: true)
        #expect(finding.now == .finding && finding.hasPlace)
        #expect(!finding.showsWayBack && !finding.offersWayBack && finding.wayBack == nil)
        tracker.ingest(fix(901, 400, 0, speed: 1))
        #expect(Self.guide(tracker, wantsWayBack: true).showsWayBack)
    }

    /// An open trail, walked from its first place, and a closed one that begins on it or crosses it.
    struct Fork: Sendable, CustomTestStringConvertible {
        var testDescription: String
        var open: [(Double, Double)]
        var closed: [(Double, Double)]

        static let all: [Fork] = [
            Fork(
                testDescription: "side by side, then apart",
                open: [(18, 200), (18, 1.2), (0, 1.2), (0, 0), (-200, 0)], closed: [(0, 0), (300, 0)]),
            Fork(
                testDescription: "the same the other way round",
                open: [(-200, 0), (0, 0), (0, 1.2), (18, 1.2), (18, 200)], closed: [(0, 0), (300, 0)]),
            Fork(
                testDescription: "a short one inside a bend",
                open: [(-200, 0), (0, 0), (12, 0), (12, 200)], closed: [(0, 0), (9.9, 6.7)]),
            Fork(
                testDescription: "beside a trail with its next bend far off",
                open: [(-200, 0), (0, 0), (0, 15), (300, 15)], closed: [(0, 0), (300, 0)]),
            Fork(
                testDescription: "across", open: [(-200, 0), (0, 0), (200, 0)], closed: [(0, -200), (0, 0), (0, 200)]),
            Fork(
                testDescription: "at a sharp angle", open: [(-200, 0), (0, 0), (200, 0)], closed: [(0, 0), (190, 34)]),
        ]
    }

    @Test(arguments: Fork.all) func noArrowLeadsOntoAClosedPart(fork: Fork) {
        let (open, closed) = (fork.open, fork.closed)
        var hike = Self.hike()
        let shut = closed.map { at($0.0, $0.1) }
        hike.lines = [open.map { at($0.0, $0.1) }, shut]
        hike.sections = [Hike.Section(kind: .closed, lines: [shut])]
        hike.access.status = .partlyClosed
        // Out from one end, and all the way back.
        var arrows = 0
        var onMap = 0
        for count in 2...open.count {
            for share in stride(from: 0.05, through: 1, by: 0.05) {
                let (a, b) = (open[count - 2], open[count - 1])
                let here: (Double, Double) = (a.0 + share * (b.0 - a.0), a.1 + share * (b.1 - a.1))
                let tracker = Self.walk(hike, Array(open.prefix(count - 1)) + [here])
                let guidance = Self.guide(tracker, hike, facing: 0, wantsWayBack: true)
                if guidance.now == .wayBackOnMap { onMap += 1 }
                guard case .wayBack(let bearing, _) = guidance.now, let place = tracker.lastFix?.coordinate else {
                    continue
                }
                arrows += 1
                for ahead in stride(from: 1.0, through: 20, by: 1) {
                    let angle = bearing * .pi / 180
                    let north = ahead * cos(angle) / 111_195
                    let east = ahead * sin(angle) / 111_195 / cos(place.latitude * .pi / 180)
                    let next = Coordinate(latitude: place.latitude + north, longitude: place.longitude + east)
                    let distance = TrailGraph(lines: [shut]).nearest(to: next)?.distance ?? 0
                    #expect(distance > 9, "\(here), \(ahead) m on")
                }
            }
        }
        #expect(arrows > 10 && onMap > 0, "\(arrows), \(onMap)")
    }

    /// The hiker is at a bend with a closed trail 8.5 m to the northeast, but GPS puts them 24.5 m further south.
    @Test func noArrowNearAClosedPartWhenGPSIsRough() {
        var hike = Self.hike()
        let shut = [at(6, 6), at(60, 60)]
        hike.lines = [[at(0, -300), at(0, 0), at(300, 0)], shut]
        hike.sections = [Hike.Section(kind: .closed, lines: [shut])]
        hike.access.status = .partlyClosed
        var tracker = HikeTracker(graph: TrailGraph(hike: hike), startedAt: 0)
        // From the east end to the bend.
        for t in 0..<290 { tracker.ingest(fix(Double(t), 290 - Double(t), 0, speed: 1)) }
        for t in 290...330 { tracker.ingest(fix(Double(t), 0, -24.5, accuracy: 25)) }
        #expect(tracker.isNearClosed)
        let guidance = Self.guide(tracker, hike, facing: 45, wantsWayBack: true)
        #expect(guidance.now == .wayBackOnMap, "\(guidance.now)")
    }

    @Test func aWarningWaitsUntilGPSHasFoundTheHiker() {
        let hike = Self.hike(closed: [[at(400, 0), at(700, 0)]], status: .partlyClosed)
        for (goesOn, losesGPS) in [(true, false), (false, false), (true, true), (false, true)] {
            var tracker = Self.walk(hike, [(0, 0), (300, 0)])
            var warnings = Warnings()
            tracker.resume(at: 1000)
            // From while the app was closed: over the edge of the closed part, and on along it.
            for t in 0...60 {
                let events = tracker.ingest(fix(420 + Double(t), 420 + Double(t), 0, speed: 1))
                #expect(warnings.toTell(events, by: tracker) == [])
            }
            #expect(tracker.status == .waitingForGPS)
            var told: [HikeTracker.Event] = []
            let found = losesGPS ? 1100.0 : 1001
            for t in stride(from: 1001, to: found, by: 1) {
                told += warnings.toTell(tracker.tick(at: t), by: tracker)
            }
            #expect(told == (losesGPS ? [.gpsLost] : []))
            // Still there, or back on the open trail by now.
            for t in 0...10 {
                let x = goesOn ? 500 + Double(t) : 300 - Double(t)
                told += warnings.toTell(tracker.ingest(fix(found + Double(t), x, 0, speed: 1)), by: tracker)
            }
            #expect(told.filter { $0 == .onClosed }.count == (goesOn ? 1 : 0), "\(told)")
        }
    }

    // MARK: Along a route

    /// 600 m of the trail and then 400 m north on another, while the first goes on east.
    private static func routeHike(closed: [[Coordinate]] = [], route: [Coordinate]? = nil) -> Hike {
        var hike = hike(closed: closed, status: closed.isEmpty ? .noClosureListed : .partlyClosed)
        hike.lines = [[at(0, 0), at(600, 0)], [at(600, 0), at(1000, 0)], [at(600, 0), at(600, 400)]]
        hike.route = Route(name: "Mine", savedAt: 0, line: route ?? [at(0, 0), at(600, 0), at(600, 400)])
        return hike
    }

    @Test func tellsHowFarAlongTheRouteTheHikerIs() throws {
        let hike = Self.routeHike()
        let tracker = Self.walk(hike, [(0, 0), (300, 0)])
        let guidance = Self.guide(tracker, hike)
        guard case .onRoute(let place) = guidance.now else {
            Issue.record("\(guidance.now)")
            return
        }
        #expect(guidance.isOwnRoute && !place.isClimbKnown)
        #expect(abs(place.total - 1000) < 5 && abs(place.left - 700) < 15)
        #expect(guidance.timeLeft == place.time)
        // Led back, the time is that of the way back.
        let back = Self.guide(tracker, hike, wantsWayBack: true)
        guard case .wayBack = back.now else {
            Issue.record("\(back.now)")
            return
        }
        #expect(back.timeLeft == nil, "300 m are too few for a time")
        let far = Self.walk(hike, [(0, 0), (500, 0)])
        #expect(
            Self.guide(far, hike, wantsWayBack: true).timeLeft.map { abs($0 - (far.forecast(for: 499)?.time ?? 0)) < 5 }
                == true)
    }

    @Test func theWayBackKnowsItsHills() throws {
        let tracker = Self.walk(Self.hike(), [(0, 0), (800, 0)])
        let level = try #require(Self.guide(tracker, wantsWayBack: true).forecast)
        var asked: [Coordinate] = []
        let guidance = Guidance(tracker, on: Self.hike(), facing: nil, wantsWayBack: true, walksOn: false) {
            asked = $0
            return Climb(up: 60, down: 0)
        }
        let hilly = try #require(guidance.forecast)
        #expect(asked == guidance.wayBack?.line && hilly.isClimbKnown && !level.isClimbKnown)
        #expect(hilly.time > level.time + 250)
    }

    @Test func leavingTheRouteLeadsBackToItAndNoTimeIsGiven() throws {
        let hike = Self.routeHike()
        let tracker = Self.walk(hike, [(0, 0), (600, 0), (800, 0)])
        #expect(tracker.status == .onTrail)
        for (facing, expected) in [(90.0, 180.0), (270, 0)] {
            let guidance = Self.guide(tracker, hike, facing: facing)
            guard case .offRoute(let distance?, let toward?) = guidance.now else {
                Issue.record("\(guidance.now)")
                continue
            }
            #expect(abs(distance - 200) < 45 && abs(toward.bearing - 270) < 1)
            #expect(abs(abs(try #require(toward.turn)) - expected) < 1)
            #expect(guidance.timeLeft == nil)
        }
        // Off every trail, that matters more.
        let off = Self.walk(hike, [(0, 0), (600, 0), (800, 0), (800, -90)])
        guard case .offTrail = Self.guide(off, hike).now else {
            Issue.record("Says nothing about leaving the trail")
            return
        }
    }

    @Test func aClosureComesBeforeTheRoute() throws {
        // The route turns off before the closed part. The hiker walks on towards it, onto it, and past it.
        let hike = Self.routeHike(closed: [[at(700, 0), at(900, 0)]])
        let ahead = Self.guide(Self.walk(hike, [(0, 0), (600, 0), (670, 0)]), hike)
        guard case .closedAhead = ahead.now else {
            Issue.record("\(ahead.now)")
            return
        }
        #expect(ahead.timeLeft == nil)
        let on = Self.guide(Self.walk(hike, [(0, 0), (600, 0), (800, 0)]), hike)
        #expect(on.now == .onClosed && on.timeLeft == nil)
        let past = Self.guide(Self.walk(hike, [(0, 0), (600, 0), (990, 0)]), hike)
        #expect(past.now == .offRoute(distance: nil, toward: nil), "\(past.now)")
        // On the route beside it, the band still says that it is there.
        let beside = Self.guide(Self.walk(hike, [(0, 0), (600, 0), (600, 20)]), hike)
        #expect(Self.guide(Self.walk(hike, [(0, 0), (300, 0)]), hike).closedNearby == nil)
        if case .onRoute = beside.now {} else { Issue.record("\(beside.now)") }
    }

    /// A trail beside the route is closed. So close to it nobody can say for sure how far along the route it is.
    @Test func nearAClosedPartTheRouteHasNoNumbers() {
        let hike = Self.routeHike(closed: [[at(620, 0), at(900, 0)]])
        let near = Self.guide(Self.walk(hike, [(0, 0), (600, 0), (600, 15)]), hike)
        #expect(near.now == .onTrail && near.closedNearby != nil, "\(near.now)")
        #expect(
            near.timeLeft
                == near.wayBack.flatMap {
                    Self.walk(hike, [(0, 0), (600, 0), (600, 15)]).forecast(for: $0.length)?.time
                })
        let further = Self.guide(Self.walk(hike, [(0, 0), (600, 0), (600, 250)]), hike)
        #expect(further.closedNearby == nil)
        if case .onRoute = further.now {} else { Issue.record("\(further.now)") }
    }

    @Test func leadsNobodyAlongARouteThatAnUnplacedClosureCouldBeOn() {
        var hike = Self.routeHike(closed: [[at(700, 0), at(900, 0)]])
        hike.access.isPlaced = false
        for places in [[(0.0, 0.0), (300, 0)], [(0, 0), (600, 0), (680, 0)]] {
            let guidance = Self.guide(Self.walk(hike, places), hike)
            switch guidance.now {
            case .onRoute, .offRoute, .routeEnd: Issue.record("\(guidance.now)")
            default: #expect(guidance.timeLeft == nil && guidance.wayBack == nil)
            }
        }
    }

    @Test func saysWhenTheRouteEndsUntilTheHikerWalksOn() {
        let hike = Self.routeHike()
        let end = Self.walk(hike, [(0, 0), (600, 0), (600, 399)])
        #expect(Self.guide(end, hike).now == .routeEnd)
        #expect(Self.guide(end, hike, walksOn: true).now == .onTrail)
        guard case .wayBack = Self.guide(end, hike, wantsWayBack: true).now else {
            Issue.record("No way back from the end")
            return
        }
    }

    /// A route that comes by the parking in the middle.
    @Test func comingByTheStartOnTheWayIsNotBeingBack() {
        var hike = Self.hike()
        hike.lines = [
            [at(0, 0), at(500, 0), at(500, 500), at(0, 500), at(0, 0)],
            [at(0, 0), at(-500, 0), at(-500, -500), at(0, -500), at(0, 0)],
        ]
        hike.route = Route(name: "Eight", savedAt: 0, line: hike.lines[0] + hike.lines[1].dropFirst())
        let first = [(0.0, 0.0), (500.0, 0.0), (500, 500), (0, 500), (0, 0)]
        let midway = Self.walk(hike, first)
        guard case .onRoute(let place) = Self.guide(midway, hike).now else {
            Issue.record("\(Self.guide(midway, hike).now)")
            return
        }
        #expect(abs(place.left - 2000) < 30)
        // Unless the hiker was on the way back.
        #expect(Self.guide(midway, hike, wantsWayBack: true).now == .back)
        let done = Self.walk(hike, first + [(-500, 0), (-500, -500), (0, -500), (0, 0)])
        #expect(Self.guide(done, hike).now == .back)
    }

    @Test func aWalkOverAClosedPartIsNotFollowed() {
        var hike = Self.hike()
        hike.shape = .loop
        hike.lines = [[at(0, 0), at(500, 0), at(500, 500), at(0, 500), at(0, 0)]]
        hike.walkMiles = 2000 / 1609.344
        #expect(hike.course != nil)
        hike.access.status = .partlyClosed
        hike.sections = [Hike.Section(kind: .closed, lines: [[at(500, 100), at(500, 200)]])]
        #expect(hike.course == nil)
    }
}

struct EstimateTests {
    @Test func saysNoMoreThanItKnows() {
        #expect(Estimate(33 * 60, at: 0).time == 35 * 60)
        #expect(Estimate(40, at: 0).time == 5 * 60, "Never nothing")
        #expect(Estimate(54 * 60, at: 0).time == 60 * 60)
        #expect(Estimate(100 * 60, at: 0).time == 105 * 60)
        #expect(Estimate(33 * 60, at: 1000 * 60).finish == 1035 * 60)
        #expect(Estimate(100 * 60, at: 1000 * 60).finish == 1095 * 60)
    }

    @Test func theTwoFitTogether() {
        for now in stride(from: 0.0, to: 3600, by: 70) {
            for time in stride(from: 60.0, to: 3000, by: 50) {
                let estimate = Estimate(time, at: now)
                #expect(abs(now + estimate.time - estimate.finish) <= 150)
                let later = estimate.next(time - 60, at: now + 200)
                #expect(abs(now + 200 + later.time - later.finish) <= 210)
            }
        }
    }

    @Test func staysUntilItIsClearlyOut() {
        var estimate = Estimate(32 * 60, at: 0)
        #expect(estimate.time == 30 * 60)
        for minutes in [32.8, 32.2, 33.3, 29, 27] {
            estimate = estimate.next(minutes * 60, at: 0)
            #expect(estimate.time == 30 * 60, "\(minutes)")
        }
        #expect(estimate.next(26 * 60, at: 0).time == 25 * 60)
        #expect(estimate.next(34 * 60, at: 0).time == 35 * 60)
        // Standing still, the way stays as long, and it gets later.
        let later = estimate.next(27 * 60, at: 20 * 60)
        #expect(later.time == estimate.time && later.finish == 50 * 60)
    }

    private func forecast(_ minutes: Double, _ shortest: Double, _ longest: Double) -> TimeForecast {
        TimeForecast(
            walking: minutes * 60, breaks: 0, shortest: shortest * 60, longest: longest * 60, isClimbKnown: true)
    }

    /// The range never promises more than is known, and has the time in it that is shown.
    @Test func theRangeIsRoundedAwayFromTheMiddle() {
        let long = Estimate(forecast(100, 81, 124), at: 1000 * 60)
        #expect(long.time == 105 * 60 && long.finish == 1095 * 60)
        #expect(long.soonest == 1080 * 60 && long.latest == 1125 * 60)
        let short = Estimate(forecast(2, 1, 3), at: 1000 * 60)
        #expect(short.finish == 1005 * 60 && short.soonest == 1000 * 60 && short.latest == 1005 * 60)
        #expect(Estimate(100 * 60, at: 0).latest == nil)
    }

    @Test func theRangeStaysUntilItIsClearlyOut() {
        var estimate = Estimate(forecast(30, 26, 37), at: 0)
        #expect(estimate.soonest == 25 * 60 && estimate.latest == 40 * 60)
        for out in [0.5, -0.8, 0.9, -0.5] {
            estimate = estimate.next(forecast(30 + out, 26 + out, 37 + out), at: 0)
            #expect(estimate.soonest == 25 * 60 && estimate.latest == 40 * 60 && estimate.finish == 30 * 60)
        }
        let later = estimate.next(forecast(30, 26, 47), at: 0)
        #expect(later.latest == 50 * 60 && later.finish == 30 * 60)
        for minute in stride(from: 0.0, to: 60, by: 0.7) {
            estimate = estimate.next(forecast(60 - minute, 55 - minute, 70 - minute), at: minute * 60)
            #expect(estimate.soonest! <= estimate.finish && estimate.finish <= estimate.latest!)
        }
    }
}
