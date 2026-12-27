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
        var tracker = HikeTracker(graph: TrailGraph(hike: hike), startedAt: 0)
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
}
