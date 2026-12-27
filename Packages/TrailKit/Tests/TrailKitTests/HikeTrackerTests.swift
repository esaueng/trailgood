import Foundation
import Testing
import WaterKit

@testable import TrailKit

struct HikeTrackerTests {
    /// 1 km of trail running east.
    private func tracker() -> HikeTracker {
        HikeTracker(graph: TrailGraph(lines: [[at(0, 0), at(1000, 0)]]), startedAt: 0)
    }

    @Test func followsAWalkAlongTheTrail() throws {
        var tracker = tracker()
        #expect(tracker.status == .waitingForGPS)
        var events: [HikeTracker.Event] = []
        for t in 0...400 { events += tracker.ingest(fix(Double(t), 1.4 * Double(t), 4)) }
        #expect(events == [.reachedTrail])
        #expect(tracker.status == .onTrail)
        #expect(abs(tracker.distance - 560) < 10)
        #expect(abs(try #require(tracker.wayBack).length - 560) < 1)
    }

    @Test func saysNothingAboutBeingOffTrailBeforeReachingIt() {
        var tracker = tracker()
        for t in 0...60 { #expect(tracker.ingest(fix(Double(t), 0, 300 - Double(t))) == []) }
        #expect(tracker.status == .notReached)
        #expect(tracker.bearingToTrail.map { $0 > 170 && $0 < 190 } == true)
        #expect(tracker.wayBack == nil)
    }

    @Test func warnsOnceAfterLeavingTheTrailAndWhenBack() {
        var tracker = tracker()
        var events: [(Double, HikeTracker.Event)] = []
        for t in 0...100 { events += tracker.ingest(fix(Double(t), 200, Double(t))).map { (Double(t), $0) } }
        for t in 101...200 { events += tracker.ingest(fix(Double(t), 200, 200 - Double(t))).map { (Double(t), $0) } }
        #expect(events.map(\.1) == [.reachedTrail, .offTrail, .backOnTrail])
        // Beyond 25 m plus 5 m accuracy from t = 31, then 10 s.
        #expect(events[1].0 == 41)
        #expect(events[2].0 == 175)
    }

    @Test func oneBadFixNeverWarns() {
        var tracker = tracker()
        var events: [HikeTracker.Event] = []
        for t in 0...60 { events += tracker.ingest(fix(Double(t), Double(t), t % 9 == 8 ? 38 : 0)) }
        #expect(events == [.reachedTrail])
    }

    @Test func poorAccuracyWidensTheTrail() {
        var tracker = tracker()
        tracker.ingest(fix(0, 0, 0))
        for t in 1...60 { #expect(tracker.ingest(fix(Double(t), 0, min(55, Double(t)), accuracy: 35)) == []) }
        #expect(tracker.status == .onTrail)
    }

    @Test func standingStillAddsNoDistance() {
        var tracker = tracker()
        for t in 0...600 {
            tracker.ingest(fix(Double(t), Double(t * 7 % 13) - 6, Double(t * 5 % 11) - 5, accuracy: 8, speed: 0.1))
        }
        #expect(tracker.distance == 0)
    }

    @Test func noticesLostGPSButNotAPhoneAtRest() {
        var tracker = tracker()
        tracker.ingest(fix(0, 0, 0))
        #expect(tracker.tick(at: 19) == [])
        tracker.setStill(true)
        #expect(tracker.tick(at: 500) == [])
        tracker.setStill(false)
        #expect(tracker.tick(at: 501) == [.gpsLost])
        #expect(tracker.tick(at: 502) == [])
        #expect(tracker.status == .gpsLost)
        #expect(tracker.ingest(fix(503, 0, 0)) == [.gpsBack])
        #expect(tracker.status == .onTrail)
    }

    @Test func aResumedHikeLooksForGPSBeforeCallingItLost() {
        var tracker = tracker()
        tracker.ingest(fix(0, 0, 0))
        tracker.resume(at: 1000)
        #expect(tracker.status == .waitingForGPS)
        #expect(tracker.tick(at: 1019) == [])
        #expect(tracker.tick(at: 1020) == [.gpsLost])
        #expect(tracker.ingest(fix(1021, 0, 0)) == [.gpsBack])
        #expect(tracker.status == .onTrail)
    }

    @Test func aGapCountsAsAStraightWalkUnlessTooFast() {
        var walked = tracker()
        walked.ingest(fix(0, 0, 0))
        walked.ingest(fix(200, 250, 0))
        #expect(abs(walked.distance - 250) < 1)
        #expect(walked.path.count == 2)
        var driven = tracker()
        driven.ingest(fix(0, 0, 0))
        driven.ingest(fix(60, 900, 0))
        #expect(driven.distance == 0)
    }

    @Test func aLongGapIsNotAWalk() {
        // 5 km in an hour with the app closed: slow enough to walk, but it was a drive.
        var tracker = tracker()
        tracker.ingest(fix(0, 0, 0))
        tracker.ingest(fix(3600, 5000, 0))
        #expect(tracker.distance == 0)
    }

    @Test func aRestBeforeAGapIsNotPartOfIt() {
        // Two minutes standing still with GPS, then nine without it.
        var walked = tracker()
        for t in 0...120 { walked.ingest(fix(Double(t), 0, 0, speed: 0)) }
        walked.ingest(fix(660, 500, 0))
        #expect(abs(walked.distance - 500) < 1)
        // Eight minutes standing still, then a one-minute drive: slow only if the rest counts.
        var driven = tracker()
        for t in 0...480 { driven.ingest(fix(Double(t), 0, 0, speed: 0)) }
        driven.ingest(fix(540, 900, 0))
        #expect(driven.distance == 0)
    }

    /// GPS drifts 35 m, gives five useless fixes, then comes back further on or on the other side.
    @Test(arguments: [(35.0, 48.0), (-35, 15)]) func driftWhileStandingStillIsNotAWalk(drift: Double, back: Double) {
        var tracker = tracker()
        tracker.ingest(fix(0, 0, 0, accuracy: 10, speed: 0))
        tracker.ingest(fix(1, drift, 0, accuracy: 10, speed: 0))
        #expect(tracker.lastFix?.t == 1)
        for t in 2...6 { tracker.ingest(fix(Double(t), drift, 0, accuracy: 100, speed: 0)) }
        tracker.ingest(fix(7, back, 0, accuracy: 10, speed: 0))
        #expect(tracker.lastFix?.t == 7)
        #expect(tracker.distance == 0)
    }

    @Test func gpsBackFarFromTheTrailIsNeverOnTheTrail() {
        var tracker = tracker()
        tracker.ingest(fix(0, 200, 0))
        _ = tracker.tick(at: 20)
        for t in 60..<70 {
            tracker.ingest(fix(Double(t), 200, 100))
            #expect(tracker.status == .waitingForGPS)
            #expect(tracker.wayBack == nil)
        }
        #expect(tracker.ingest(fix(70, 200, 100)) == [.offTrail])
        #expect(tracker.status == .offTrail)
    }

    @Test func gpsBackOnTheTrailSaysSoAtOnce() {
        var tracker = tracker()
        tracker.ingest(fix(0, 200, 0))
        _ = tracker.tick(at: 20)
        tracker.ingest(fix(60, 230, 0))
        #expect(tracker.status == .onTrail)
        #expect(tracker.wayBack != nil)
    }

    /// A trail along the x axis with a closed branch going north from x = 200.
    private func besideClosed() -> HikeTracker {
        let lines = [[at(0, 0), at(200, 0)], [at(200, 0), at(1000, 0)], [at(200, 0), at(200, 400)]]
        return HikeTracker(graph: TrailGraph(lines: lines, closed: [lines[2]]), startedAt: 0)
    }

    @Test func warnsOnceEachTimeAClosedStretchIsNear() {
        var tracker = besideClosed()
        var warnedAt: [Double] = []
        // Along the open trail, 350 m past the branch, and back to it.
        for t in 0..<900 {
            let x = t < 550 ? Double(t) : 1100 - Double(t)
            if tracker.ingest(fix(Double(t), x, 0, speed: 1)).contains(.nearClosed) { warnedAt.append(x) }
            #expect(tracker.status == .onTrail)
            #expect(tracker.wayBack != nil)
        }
        #expect(warnedAt.count == 2)
        #expect(zip(warnedAt, [150.0, 250]).allSatisfy { abs($0 - $1) <= 1 })
    }

    @Test func saysSoOnAClosedStretchAndGivesNoWayAlongIt() {
        var tracker = besideClosed()
        for t in 0...200 { tracker.ingest(fix(Double(t), Double(t), 0, speed: 1)) }
        for t in 1...100 { tracker.ingest(fix(200 + Double(t), 200, Double(t), speed: 1)) }
        #expect(tracker.status == .onClosed)
        #expect(tracker.wayBack == nil)
        for t in 1...100 { tracker.ingest(fix(300 + Double(t), 200, 100 - Double(t), speed: 1)) }
        for t in 1...30 { tracker.ingest(fix(400 + Double(t), 200 - Double(t), 0, speed: 1)) }
        #expect(tracker.status == .onTrail)
        #expect(abs((tracker.wayBack?.length ?? 0) - 170) < 2)
    }

    @Test func aHikeStartedAtTheJunctionKeepsItsWayBack() {
        // GPS puts the hiker 4 m up the closed branch.
        var tracker = besideClosed()
        tracker.ingest(fix(0, 200, 4, speed: 1))
        #expect(tracker.status == .onTrail)
        for t in 1...100 { tracker.ingest(fix(Double(t), 200 + Double(t), 0, speed: 1)) }
        #expect(abs((tracker.wayBack?.length ?? 0) - 100) < 2)
    }

    @Test func oneBadFixDoesNotEndAClosedStretch() {
        var tracker = besideClosed()
        for t in 0...200 { tracker.ingest(fix(Double(t), Double(t), 0, speed: 1)) }
        for t in 1...15 { tracker.ingest(fix(200 + Double(t), 200, Double(t), speed: 1)) }
        #expect(tracker.status == .onClosed)
        tracker.ingest(fix(216, 212, 4, speed: 1))
        #expect(tracker.status == .onClosed)
        #expect(tracker.wayBack == nil)
        for t in 17...30 { tracker.ingest(fix(200 + Double(t), 200, 15, speed: 1)) }
        #expect(tracker.status == .onClosed)
    }

    @Test func offTheTrailPointsToAPartThatIsNotClosed() throws {
        var tracker = besideClosed()
        tracker.ingest(fix(0, 300, 0))
        // The closed branch is 100 m west, and the open trail 200 m south.
        for t in 60...75 { tracker.ingest(fix(Double(t), 300, 200, speed: 0)) }
        #expect(tracker.status == .offTrail)
        #expect(abs(try #require(tracker.nearest).distance - 200) < 1)
        #expect(abs(try #require(tracker.bearingToTrail) - 180) < 1)
        #expect(tracker.isCloserPartClosed)
        #expect(tracker.hasOpenTrail)
        tracker.ingest(fix(120, 340, 100))
        #expect(!tracker.isCloserPartClosed)
    }

    @Test func stillPointsToATrailThatIsAllClosed() throws {
        let line = [at(0, 0), at(1000, 0)]
        var tracker = HikeTracker(graph: TrailGraph(lines: [line], closed: [line]), startedAt: 0)
        tracker.ingest(fix(0, 500, 200))
        #expect(abs(try #require(tracker.nearest).distance - 200) < 1)
        #expect(!tracker.hasOpenTrail)
        #expect(!tracker.isCloserPartClosed)
    }

    @Test func saysSoOnceEachTimeTheHikerStepsOntoAClosedPart() {
        var tracker = besideClosed()
        var told: [Double] = []
        // Along the trail, 100 m up the closed branch and back, twice.
        for t in 0..<800 {
            let s = Double(t % 400)
            let place = s < 200 ? (t < 400 ? s : 200 + min(s, 200 - s), 0) : (200, 100 - abs(s - 300))
            if tracker.ingest(fix(Double(t), place.0, place.1, speed: 1)).contains(.onClosed) { told.append(Double(t)) }
        }
        // Closed from 10 m up the branch, then 5 s.
        #expect(told.count == 2)
        #expect(zip(told, [215.0, 615]).allSatisfy { abs($0 - $1) <= 1 })
    }

    @Test func oneBadFixOnAClosedPartNeverWarns() {
        var tracker = besideClosed()
        for t in 0...100 {
            let isBad = t % 10 == 9
            let events = tracker.ingest(fix(Double(t), isBad ? 200 : 215, isBad ? 14 : 0, speed: 1))
            #expect(!events.contains(.onClosed))
        }
    }

    @Test func steppingOffTheTrailOntoAClosedPartIsNotGoodNews() {
        var tracker = besideClosed()
        tracker.ingest(fix(0, 400, 0))
        for t in 60...80 { tracker.ingest(fix(Double(t), 300, 200, speed: 0)) }
        #expect(tracker.status == .offTrail)
        var events: [HikeTracker.Event] = []
        for t in 81...120 { events += tracker.ingest(fix(Double(t), max(200, 300 - 3 * Double(t - 80)), 200)) }
        #expect(tracker.status == .onClosed)
        #expect(events.contains(.onClosed))
        #expect(!events.contains(.backOnTrail))
    }

    @Test func aFixFromBeforeTheStartIsLeftOut() {
        var tracker = HikeTracker(graph: TrailGraph(lines: [[at(0, 0), at(1000, 0)]]), startedAt: 300)
        #expect(tracker.ingest(fix(0, 700, 0)) == [])
        #expect(tracker.lastFix == nil)
        for t in 300...400 { tracker.ingest(fix(Double(t), Double(t - 300), 0, speed: 1)) }
        #expect(abs(tracker.distance - 100) < 10)
        #expect(abs((tracker.wayBack?.length ?? 0) - 100) < 1)
    }

    /// Ten minutes in one place, where every sixth fix is just good enough. Small jumps are slow enough to walk.
    @Test(arguments: [8.0, 20], [0, 0.2, nil])
    func poorGPSWhileStandingStillAddsNoDistance(out: Double, speed: Double?) {
        var tracker = tracker()
        for t in 0...600 {
            let side = Double(t / 6 % 2 * 2 - 1)
            tracker.ingest(fix(Double(t), out * side, 0, accuracy: t % 6 == 0 ? 38 : 45, speed: speed))
        }
        #expect(tracker.lastFix?.t == 600)
        #expect(tracker.distance == 0)
    }

    /// GPS that is good and out by up to its accuracy, and that drops out for a while now and then.
    @Test(arguments: [(5.0, 1.3), (15, 1.3), (30, 1.3), (30, nil)])
    func poorGPSKeepsTheLengthOfAWalk(accuracy: Double, speed: Double?) {
        var tracker = tracker()
        for t in 0...3000 where t % 500 < 440 {
            let off = 0.6 * accuracy * sin(Double(t) / 7)
            tracker.ingest(fix(Double(t), 1.3 * Double(t), off, accuracy: accuracy, speed: speed))
        }
        #expect(abs(tracker.distance / 3900 - 1) < 0.05, "\(tracker.distance)")
    }

    /// 500 m on foot, then ten minutes in a car that stops at a junction halfway.
    private func hikeAndDrive(_ speed: Double, events: inout [HikeTracker.Event]) -> HikeTracker {
        var tracker = tracker()
        for t in 0...500 { events += tracker.ingest(fix(Double(t), Double(t), 0, speed: 1)) }
        var x = 500.0
        for t in 501...1100 {
            let now = 800..<840 ~= t ? 0 : speed
            x += now
            events += tracker.ingest(fix(Double(t), x, 0, speed: now))
        }
        return tracker
    }

    @Test(arguments: [8.0, 15, 30]) func drivingOffIsNotHiking(speed: Double) throws {
        var events: [HikeTracker.Event] = []
        var tracker = hikeAndDrive(speed, events: &events)
        #expect(abs(tracker.distance - 500) < 20)
        #expect(events.filter { $0 == .driving }.count == 1)
        // It ends where the drive began, also after the steps from the car to the door.
        #expect(abs(tracker.end(at: 1100).at - 502) < 8)
        let home = try #require(tracker.lastFix)
        for t in 1...150 {
            var step = home
            step.t += Double(t)
            step.longitude += Double(t) * 1.2 / 78_800
            step.speed = 1.2
            tracker.ingest(step)
        }
        #expect(abs(tracker.end(at: 1300).at - 502) < 8)
        #expect(abs(tracker.end(at: 1300).distance - 500) < 20)
    }

    @Test func aHikeGoesOnAfterADriveBetweenTwoTrails() throws {
        var events: [HikeTracker.Event] = []
        var tracker = hikeAndDrive(15, events: &events)
        let parked = try #require(tracker.lastFix)
        for t in 1...600 {
            var step = parked
            step.t += Double(t)
            step.longitude += Double(t) * 1.2 / 78_800
            step.speed = 1.2
            tracker.ingest(step)
        }
        #expect(abs(tracker.distance - 500 - 720) < 40)
        #expect(tracker.endBeforeDrive == nil)
        #expect(tracker.end(at: 1700).at == 1700)
    }

    @Test func aFastFixOrARunIsNotADrive() {
        var tracker = tracker()
        for t in 0...600 {
            let events = tracker.ingest(fix(Double(t), 4 * Double(t), 0, speed: t % 100 == 50 ? 9 : 4))
            #expect(!events.contains(.driving))
        }
        #expect(abs(tracker.distance / 2400 - 1) < 0.02)
    }

    @Test func aHikeGoneOnWithButNotMovedEndsAtItsLastFix() {
        var tracker = tracker()
        for t in 0...100 { tracker.ingest(fix(Double(t), Double(t), 0, speed: 1)) }
        #expect(tracker.end(at: 130).at == 130)
        tracker.resume(at: 90_000)
        #expect(tracker.end(at: 90_010).at == 100)
        tracker.ingest(fix(90_020, 100, 0))
        #expect(tracker.end(at: 90_030).at == 90_030)
    }

    @Test func givesNoDirectionPastAClosedPart() throws {
        // The first 100 m of the trail is closed.
        let line = [at(0, 0), at(1000, 0)]
        func off(_ x: Double, _ y: Double) -> HikeTracker {
            var tracker = HikeTracker(graph: TrailGraph(lines: [line], closed: [[line[0], at(100, 0)]]), startedAt: 0)
            tracker.ingest(fix(0, x, y))
            return tracker
        }
        // West of it, straight on leads along all of the closed part.
        #expect(off(-60, 0).isBehindClosedPart)
        #expect(off(-60, 0).bearingToTrail == nil)
        #expect(abs(try #require(off(-60, 0).nearest).distance - 160) < 1)
        // Beside it, the way is clear.
        #expect(!off(50, 100).isBehindClosedPart)
        #expect(off(50, 100).bearingToTrail != nil)
        #expect(!off(300, 100).isBehindClosedPart)
        // A closed branch across the way, and one that only starts where the way ends.
        let lines = [[at(0, 0), at(500, 0)], [at(0, 0), at(0, 400)]]
        let across = [at(-50, -200), at(-50, 200)]
        var tracker = HikeTracker(graph: TrailGraph(lines: lines + [across], closed: [across]), startedAt: 0)
        tracker.ingest(fix(0, -100, 100))
        #expect(tracker.isBehindClosedPart)
        tracker = HikeTracker(graph: TrailGraph(lines: lines, closed: [lines[1]]), startedAt: 0)
        tracker.ingest(fix(0, -100, -100))
        #expect(!tracker.isBehindClosedPart)
    }

    /// A closed part right before the way ends: one across it, and a short footbridge along it.
    @Test(arguments: [[(-3.0, -50.0), (-3, 50)], [(-0.5, -50), (-0.5, 50)], [(-6, 0), (0, 0)]], [-35.0, -9])
    func givesNoDirectionPastAClosedPartAtTheTrail(closed: [(Double, Double)], from: Double) throws {
        let part = closed.map { at($0.0, $0.1) }
        let graph = TrailGraph(lines: [[at(0, 0), at(1000, 0)], part], closed: [part])
        var tracker = HikeTracker(graph: graph, startedAt: 0)
        tracker.ingest(fix(0, from, 0))
        #expect(abs(try #require(tracker.nearest).distance + from) < 0.1)
        #expect(tracker.bearingToTrail == nil)
        // From the other side it is not in the way.
        tracker = HikeTracker(graph: graph, startedAt: 0)
        tracker.ingest(fix(0, 20, -from))
        #expect(tracker.bearingToTrail != nil)
    }

    @Test func aDriveThatBeginsWithoutGPSEndsTheHikeBeforeTheGap() {
        var tracker = tracker()
        for t in 0...500 { tracker.ingest(fix(Double(t), Double(t), 0, speed: 1)) }
        let hiked = tracker.distance
        for t in 0...60 { tracker.ingest(fix(620 + Double(t), 700 + 15 * Double(t), 0, speed: 15)) }
        #expect(tracker.distance == hiked)
        #expect(tracker.end(at: 700).at == 500)
        #expect(tracker.end(at: 700).distance == hiked)
    }

    /// GPS that measures no speed, and GPS that comes back only now and then.
    @Test(arguments: [(nil, 1), (1.2, 20)]) func aWalkAfterADriveCounts(speed: Double?, every: Int) throws {
        var events: [HikeTracker.Event] = []
        var tracker = hikeAndDrive(15, events: &events)
        let parked = try #require(tracker.lastFix)
        for t in stride(from: every, through: 600, by: every) {
            var step = parked
            step.t += Double(t)
            step.longitude += Double(t) * 1.2 / 78_800
            step.speed = speed
            tracker.ingest(step)
        }
        #expect(abs(tracker.distance - 500 - 720) < 40, "\(tracker.distance)")
        #expect(!tracker.isDriving)
        #expect(tracker.end(at: 1700).at == 1700)
    }

    /// At a red light, then without GPS until 300 m further on, and parked there. No speed is measured.
    @Test func aGapInADriveIsNotTheWalkAfterIt() throws {
        var events: [HikeTracker.Event] = []
        var tracker = hikeAndDrive(15, events: &events)
        let hiked = tracker.end(at: 1100)
        let light = try #require(tracker.lastFix)
        for (time, east) in [(1.0, 0.0), (301, 300)] + (302...420).map({ (Double($0), 300.0) }) {
            var step = light
            step.t += time
            step.longitude += east / 78_800
            step.speed = nil
            tracker.ingest(step)
            if time == 301 { #expect(tracker.isDriving && tracker.end(at: step.t) == hiked) }
        }
        #expect(!tracker.isDriving)
        #expect(tracker.distance == hiked.distance)
        #expect(tracker.end(at: 1500) == hiked)
    }

    /// A queue of cars seen only once in a while, without a speed. In one case also for a few seconds each time.
    @Test(arguments: [1, 10]) func creepingInAQueueIsNotTheWalkAfterADrive(seen: Int) throws {
        var events: [HikeTracker.Event] = []
        var tracker = hikeAndDrive(15, events: &events)
        let hiked = tracker.end(at: 1100)
        var step = try #require(tracker.lastFix)
        step.speed = nil
        for _ in 0..<12 {
            step.t += 65
            step.longitude += 25 / 78_800
            for _ in 0..<seen {
                step.t += 1
                tracker.ingest(step)
            }
        }
        #expect(tracker.distance == hiked.distance)
        #expect(tracker.end(at: 3000) == hiked)
    }

    /// 510 m on foot between two drives, 50 m of it out and back with rough GPS, which can't be told from standing.
    @Test func aSecondWalkOf500MetresIsKeptWhenGPSMissesATenth() throws {
        var events: [HikeTracker.Event] = []
        var tracker = hikeAndDrive(15, events: &events)
        let hiked = tracker.distance
        var step = try #require(tracker.lastFix)
        func go(_ metres: Int, _ speed: Double, accuracy: Double = 5) {
            for _ in 0..<Int(Double(metres) / abs(speed)) {
                step.t += 1
                step.longitude += speed / 78_800
                step.horizontalAccuracy = accuracy
                step.speed = abs(speed)
                tracker.ingest(step)
            }
        }
        func rest() {
            step.t += 40
            step.speed = 0
            tracker.ingest(step)
        }
        go(230, 1)
        rest()
        go(25, 1, accuracy: 20)
        go(25, -1, accuracy: 20)
        rest()
        go(230, 1)
        let walked = tracker.distance - hiked
        #expect(450..<500 ~= walked, "\(walked)")
        go(900, 15)
        #expect(tracker.end(at: step.t).at == step.t - 60)
        #expect(abs(tracker.distance - hiked - walked) < 1, "\(tracker.distance - hiked)")
    }

    /// Lines of cars at walking pace, each further than a hiker has to walk for the hike to go on, and then home.
    @Test func crawlingInTrafficDoesNotMoveTheEndOfTheHike() throws {
        var events: [HikeTracker.Event] = []
        var tracker = hikeAndDrive(15, events: &events)
        let hiked = tracker.end(at: 1100)
        var step = try #require(tracker.lastFix)
        func go(_ speed: Double, _ seconds: Int) {
            for _ in 0..<seconds {
                step.t += 1
                step.longitude += speed / 78_800
                step.speed = speed
                tracker.ingest(step)
            }
        }
        for _ in 0..<3 {
            go(2.5, 120)
            #expect(tracker.endBeforeDrive == nil)
            go(15, 60)
            #expect(tracker.end(at: step.t) == hiked)
        }
        go(1, 100)
        #expect(!tracker.isDriving)
        #expect(tracker.end(at: step.t) == hiked)
        // A second trail, long enough to be one.
        go(1, 600)
        go(15, 60)
        #expect(tracker.end(at: step.t).at == step.t - 60)
    }

    /// Every 20 s a fix 40 m to the side, on a walk after the drive.
    @Test(arguments: [1, nil]) func badFixesAfterADriveDoNotHideTheWalk(speed: Double?) throws {
        var events: [HikeTracker.Event] = []
        var tracker = hikeAndDrive(15, events: &events)
        let hiked = tracker.distance
        let car = try #require(tracker.lastFix)
        for t in 1...400 {
            var step = car
            step.t += Double(t)
            step.longitude += Double(t) / 78_800
            step.latitude += t % 20 == 0 ? 40 / 111_195 : 0
            step.horizontalAccuracy = 10
            step.speed = speed
            tracker.ingest(step)
        }
        #expect(!tracker.isDriving)
        #expect(tracker.endBeforeDrive == nil)
        // Without a speed, nothing tells such a fix from a walk there and back.
        #expect(350...(speed == nil ? 900 : 420) ~= tracker.distance - hiked, "\(tracker.distance - hiked)")
    }

    /// 50 s at a light, 100 m without GPS and slowly on, all without a speed. The light must not make up for the rest.
    @Test func drivingOnSlowlyAfterAStopIsStillADrive() throws {
        var events: [HikeTracker.Event] = []
        var tracker = hikeAndDrive(15, events: &events)
        var step = try #require(tracker.lastFix)
        step.speed = nil
        func go(_ metres: Double, _ seconds: Double) {
            step.t += seconds
            step.longitude += metres / 78_800
            tracker.ingest(step)
        }
        for _ in 0..<50 { go(0, 1) }
        go(100, 31)
        for _ in 0..<65 { go(5, 1) }
        #expect(tracker.isDriving)
    }

    /// A walk to the car, a line of cars, a second trail, and home: neither of the first two is part of the hike.
    @Test func whatIsTakenBackAfterADriveIsNotCountedLater() throws {
        var events: [HikeTracker.Event] = []
        var tracker = hikeAndDrive(15, events: &events)
        let (hiked, path) = (tracker.end(at: 1100), tracker.path)
        var step = try #require(tracker.lastFix)
        func go(_ speed: Double, _ seconds: Int) {
            for _ in 0..<seconds {
                step.t += 1
                step.longitude += speed / 78_800
                step.speed = speed
                tracker.ingest(step)
            }
        }
        for (speed, seconds) in [(1, 100), (2.5, 120)] {
            go(speed, seconds)
            go(15, 60)
            #expect(tracker.distance == hiked.distance)
            #expect(tracker.path == path)
        }
        go(1, 600)
        go(15, 60)
        #expect(abs(tracker.end(at: step.t).distance - hiked.distance - 600) < 10)
        #expect(tracker.path.count == path.count + 1)
    }

    /// 50 m on foot after the drive, a rest without fixes at the same place, and 250 m more. GPS can be rough until
    /// the rest.
    @Test(arguments: [31, 300], [5.0, 36]) func aRestSoonAfterADriveKeepsTheWalkBeforeIt(
        rest: Int, accuracy: Double
    ) throws {
        var events: [HikeTracker.Event] = []
        var tracker = hikeAndDrive(15, events: &events)
        let hiked = tracker.distance
        let parked = try #require(tracker.lastFix)
        for walked in 1...300 {
            var step = parked
            step.t += Double(walked + (walked > 50 ? rest : 0))
            step.longitude += Double(walked) / 78_800
            step.horizontalAccuracy = walked > 50 ? 5 : accuracy
            step.speed = walked == 51 ? 0 : 1
            tracker.ingest(step)
        }
        #expect(abs(tracker.distance - hiked - 300) < 15, "\(tracker.distance - hiked)")
        #expect(tracker.end(at: 2000).at == 2000)
    }

    /// The rough fix is out by no more than it says it can be.
    @Test(arguments: [0, nil], [true, false]) func aRoughFixAndAGoodOneAreNotAWalk(speed: Double?, isFirst: Bool) {
        var tracker = tracker()
        if !isFirst { tracker.ingest(fix(0, 0, 0, speed: speed)) }
        tracker.ingest(fix(40, isFirst ? 35 : 100, 0, accuracy: 36, speed: speed))
        for t in 2...6 { tracker.ingest(fix(40 * Double(t), 0, 0, speed: speed)) }
        #expect(tracker.distance == 0)
    }

    /// Round a square of 25 m, twice, after a rough first fix. Then the same with a rest before it.
    @Test(arguments: [1, nil], [1, 40]) func aRoughFirstFixDoesNotHideAShortLoop(speed: Double?, rest: Double) {
        var tracker = tracker()
        tracker.ingest(fix(0, 10, 0, accuracy: 36, speed: 0))
        tracker.ingest(fix(rest, 0, 0, speed: 0))
        for walked in 1...200 {
            let (side, along) = (walked / 25 % 4, Double(walked % 25))
            let place = [(along, 0), (25, along), (25 - along, 25), (0, 25 - along)][side]
            tracker.ingest(fix(rest + Double(walked), place.0, place.1, speed: speed))
        }
        // Without a speed only every 15 m counts, which cuts the corners of so small a square.
        #expect(abs(tracker.distance - 200) < (speed == nil ? 50 : 10), "\(tracker.distance)")
    }

    /// Without a speed, a gap of more than ten minutes could also be a drive.
    @Test(arguments: [(1, 40, 0), (1, 900, 0), (nil, 40, nil), (nil, 40, 0)])
    func aRestAfterRoughGPSKeepsTheWalkBeforeIt(speed: Double?, rest: Double, after: Double?) {
        var tracker = tracker()
        for t in 0...50 { tracker.ingest(fix(Double(t), Double(t), 0, accuracy: 36, speed: speed)) }
        tracker.ingest(fix(50 + rest, 50, 0, speed: after))
        for t in 1...250 { tracker.ingest(fix(50 + rest + Double(t), 50 + Double(t), 0, speed: speed)) }
        #expect(abs(tracker.distance - 300) < 15, "\(tracker.distance)")
    }

    /// Two gaps with 55 m between them, each too short to count at once: together they are further than one gap allows.
    @Test func aGapSoonAfterAGapCounts() {
        var tracker = tracker()
        tracker.ingest(fix(0, 0, 0, speed: 0))
        tracker.ingest(fix(40, 25, 0, accuracy: 30, speed: 1))
        for t in 1...55 { tracker.ingest(fix(40 + Double(t), 25 + Double(t), 0, accuracy: 30, speed: 1)) }
        tracker.ingest(fix(127, 110, 0, speed: 0))
        #expect(abs(tracker.distance - 110) < 1, "\(tracker.distance)")
    }

    /// 50 m on foot after the drive, a rest with a few fixes 9 m out either way, and 160 m more.
    @Test func driftInARestSoonAfterADriveIsNotAGapInTheDrive() throws {
        var events: [HikeTracker.Event] = []
        var tracker = hikeAndDrive(15, events: &events)
        let hiked = tracker.distance
        let parked = try #require(tracker.lastFix)
        func ingest(_ time: Double, _ east: Double, accuracy: Double = 5, speed: Double) {
            var step = parked
            step.t += time
            step.longitude += east / 78_800
            step.horizontalAccuracy = accuracy
            step.speed = speed
            tracker.ingest(step)
        }
        for t in 1...50 { ingest(Double(t), Double(t), speed: 1) }
        for (n, out) in [9.0, -9, 0].enumerated() { ingest(90 + 40 * Double(n), 50 + out, accuracy: 10, speed: 0) }
        for t in 1...160 { ingest(170 + Double(t), 50 + Double(t), speed: 1) }
        #expect(abs(tracker.distance - hiked - 210) < 11, "\(tracker.distance - hiked)")
        #expect(tracker.end(at: 2000).at == 2000)
    }

    /// GPS that comes back now and then, 8 m out either way, at first with the speed of a walk.
    @Test func aFalseSpeedAtRestIsNotAWalk() {
        var tracker = tracker()
        for n in 0..<30 {
            let (time, out) = (100 * Double(n), n % 2 == 0 ? 8.0 : -8)
            for t in 0...5 { tracker.ingest(fix(time + Double(t), out, 0, accuracy: 8, speed: t < 2 ? 1 : 0)) }
        }
        // No more than the false speed itself adds up to, 1 m each time.
        #expect(tracker.distance < 30, "\(tracker.distance)")
    }

    /// Straight on, but every other 25 m without GPS and ending in a stop. That fix can be short of the place.
    @Test(arguments: [(1, 9, 0), (1, 16, 15), (nil, 9, 0)])
    func shortGapsBeforeAStopCount(speed: Double?, accuracy: Double, short: Double) {
        var tracker = tracker()
        for t in 0...500 { tracker.ingest(fix(Double(t), Double(t), 0, speed: speed)) }
        var (time, east) = (500.0, 500.0)
        for _ in 0..<5 {
            (time, east) = (time + 40, east + 25)
            tracker.ingest(fix(time, east - short, 0, accuracy: accuracy, speed: speed.map { _ in 0 }))
            for _ in 0..<25 {
                (time, east) = (time + 1, east + 1)
                tracker.ingest(fix(time, east, Int(time) % 2 == 0 ? 1 : -1, speed: speed))
            }
        }
        #expect(abs(tracker.distance - 750) < 15, "\(tracker.distance)")
    }

    /// 60 m without GPS and 610 m with it, where the first places after each rest are 26 m to the side. The measured
    /// speed and its margin still limit it.
    @Test(arguments: [1, 5]) func badFixesAfterARestAreNotAWalk(bad: Int) {
        var tracker = tracker()
        tracker.ingest(fix(0, -60, 0, speed: 1))
        var time = 59.0
        for metre in 0...610 {
            time += 1
            let isAfterRest = 1...bad ~= metre % 100 && metre > 100
            tracker.ingest(fix(time, Double(metre), isAfterRest ? 26 : 0, accuracy: isAfterRest ? 8 : 5, speed: 1))
            if metre % 100 == 0, 1...500 ~= metre {
                time += 40
                tracker.ingest(fix(time, Double(metre), 0, speed: 0))
            }
        }
        #expect(660...(60 + 610 * 1.05) ~= tracker.distance, "\(tracker.distance)")
    }

    /// Places that keep jumping after a gap, `side` m to one side and then the other. The walk goes on counting.
    @Test(arguments: [3.2, 8]) func jumpingPlacesDoNotStopTheCount(side: Double) {
        var tracker = tracker()
        for t in 0...240 { tracker.ingest(fix(Double(t), Double(t), 0, speed: 1)) }
        tracker.ingest(fix(280, 266, -side, speed: 0))
        for t in 1...160 {
            tracker.ingest(fix(280 + Double(t), 266 + Double(t), t % 11 == 0 ? -side : side, speed: 1))
        }
        // Out by less than twice the accuracy is not a jump. More than that hides the 26 m without GPS, and no more.
        #expect((side < 5 ? 425 : 410)...(426 * 1.05) ~= tracker.distance, "\(tracker.distance)")
        #expect(tracker.path.last?.count ?? 0 > 15)
    }

    /// What was measured since a part without a speed is not counted again when the next gap is too long to count.
    @Test func whatIsMeasuredBeforeALongGapCountsOnce() {
        var tracker = tracker()
        for t in 0...25 {
            tracker.ingest(fix(Double(t), Double(t), 0, accuracy: 10, speed: 1...2 ~= t ? nil : 1))
        }
        tracker.ingest(fix(2000, 3000, 0, accuracy: 10, speed: 1))
        #expect(20...26 ~= tracker.distance, "\(tracker.distance)")
    }

    /// Nor when a much better place follows two rests with rough GPS.
    @Test func whatIsMeasuredBetweenTwoRestsCountsOnce() {
        var tracker = tracker()
        tracker.ingest(fix(0, 0, 0, accuracy: 30, speed: 0))
        for t in 0...55 { tracker.ingest(fix(40 + Double(t), Double(t), 0, accuracy: 30, speed: t == 0 ? 0 : 1)) }
        tracker.ingest(fix(140, 55, 0, speed: 0))
        #expect(50...58 ~= tracker.distance, "\(tracker.distance)")
    }

    /// 36 m out and 26 m back with rough GPS, too little to count each time, between two rests on the way.
    @Test func aTurnBackBeforeARestCounts() {
        var tracker = tracker()
        var (time, place) = (0.0, 0.0)
        func walk(_ metres: Int, _ way: Double, accuracy: Double = 5, missing: Bool = false) {
            for metre in 1...metres {
                time += 1
                place += way
                tracker.ingest(fix(time, place, 0, accuracy: accuracy, speed: missing && metre == 1 ? nil : 1))
            }
        }
        func rest(accuracy: Double = 5) {
            time += 40
            tracker.ingest(fix(time, place, 0, accuracy: accuracy, speed: 0))
        }
        tracker.ingest(fix(0, 0, 0, speed: 0))
        walk(224, 1)
        rest()
        walk(36, 1, accuracy: 20, missing: true)
        walk(26, -1, accuracy: 20)
        rest()
        walk(246, 1)
        #expect(510...560 ~= tracker.distance, "\(tracker.distance)")
    }

    /// A few seconds with no speed, and then a fix 24 m to the side.
    @Test func aBadFixAfterSecondsWithoutASpeedLosesNothing() {
        var tracker = tracker()
        for t in 0...300 {
            let second = t % 24
            tracker.ingest(fix(Double(t), Double(t), second == 6 ? 24 : 0, speed: second < 6 ? nil : 1))
        }
        #expect(285...315 ~= tracker.distance, "\(tracker.distance)")
    }

    /// 10 m without GPS, too short to count, and then twice round a square of 25 m.
    @Test func aShortGapDoesNotHideTheWalkAfterIt() {
        var tracker = tracker()
        tracker.ingest(fix(0, -10, 0, accuracy: 15, speed: 0))
        for walked in 0...200 {
            let (side, along) = (walked / 25 % 4, Double(walked % 25))
            let place = [(along, 0), (25, along), (25 - along, 25), (0, 25 - along)][side]
            tracker.ingest(fix(40 + Double(walked), place.0, place.1, accuracy: 15, speed: 1))
        }
        #expect(tracker.distance > 150 && tracker.distance < 215, "\(tracker.distance)")
    }

    @Test func aWalkSeenOnlyAtItsStopsCounts() {
        var tracker = tracker()
        for t in 0...10 { tracker.ingest(fix(40 * Double(t), t % 2 == 0 ? 0 : 40, 0, speed: 0)) }
        #expect(abs(tracker.distance - 400) < 20, "\(tracker.distance)")
    }

    @Test func driftWhileAtRestWithFewFixesIsNotAWalk() {
        var tracker = tracker()
        for t in 0..<20 { tracker.ingest(fix(40 * Double(t), t % 2 == 0 ? 0 : 20, 0, speed: 0)) }
        #expect(tracker.distance == 0)
        // Walked without GPS and at rest again: too far to be drift.
        tracker.ingest(fix(1000, 200, 0, speed: 0))
        #expect(abs(tracker.distance - 200) < 21)
    }

    /// GPS says that the hiker stands still, then nothing about speed for a while, and they walk off at once.
    @Test(arguments: [4.0, 6]) func aStartStaysWhileThereIsNoSpeed(pace: Double) {
        var tracker = HikeTracker(graph: TrailGraph(lines: [[at(0, 0), at(300, 0)]]), startedAt: 0)
        tracker.ingest(fix(0, 0, 0, speed: nil))
        tracker.ingest(fix(1, 0, 0, speed: 0))
        for t in 2...40 { tracker.ingest(fix(Double(t), pace * Double(t - 1), 0, speed: t < 13 ? nil : pace)) }
        #expect(tracker.start.map { $0.distance(to: at(0, 0)) < 1 } == true)
    }

    /// Someone runs off at once, with two fixes further along than they are. The first of them has no speed.
    @Test func aStartStaysWhenASpeedIsMissing() {
        var tracker = HikeTracker(graph: TrailGraph(lines: [[at(0, 0), at(300, 0)]]), startedAt: 0)
        let places = [0.0, 16, 18] + (3...30).map { 5 * Double($0) }
        for (t, place) in places.enumerated() {
            tracker.ingest(fix(Double(t), place, 0, accuracy: 8, speed: t == 1 ? nil : 5))
        }
        #expect(tracker.start.map { $0.distance(to: at(0, 0)) < 1 } == true)
    }

    /// The first fix is further out than it says, and one of those after it has no speed.
    @Test(arguments: [2.0, 3, nil]) func aBadStartIsNoStartWhenASpeedIsMissing(missing: Double?) {
        var tracker = HikeTracker(graph: TrailGraph(lines: [[at(0, 0), at(300, 0)]]), startedAt: 0)
        tracker.ingest(fix(0, 15, 0, accuracy: 8, speed: 0))
        for t in 1...25 { tracker.ingest(fix(Double(t), 0, 0, accuracy: 8, speed: Double(t) == missing ? nil : 0)) }
        #expect(tracker.start.map { $0.distance(to: at(0, 0)) < 1 } == true)
    }

    /// GPS begins far away and without a speed, and then has it right.
    @Test func aBadStartWithoutASpeedIsNoStart() {
        var tracker = HikeTracker(graph: TrailGraph(lines: [[at(0, 0), at(300, 0)]]), startedAt: 0)
        var events: [HikeTracker.Event] = []
        for t in 0...1 { events += tracker.ingest(fix(Double(t), 70, 0, accuracy: 40, speed: nil)) }
        for t in 7...25 { events += tracker.ingest(fix(Double(t), 0, 0, accuracy: 20, speed: 0)) }
        for t in 26...200 { events += tracker.ingest(fix(Double(t), Double(t - 25), 0, accuracy: 20, speed: 1)) }
        #expect(events == [.reachedTrail] && tracker.hasLeftStart)
        #expect(tracker.start.map { $0.distance(to: at(0, 0)) < 5 } == true)
    }

    /// Someone who runs from the end of the trail right on into the woods is still told.
    @Test(arguments: [1.4, 4, 6.8], [false, true]) func leavingTheTrailAtOnceIsTold(speed: Double, isMeasured: Bool) {
        var tracker = HikeTracker(graph: TrailGraph(lines: [[at(-200, 0), at(0, 0)]]), startedAt: 0)
        var events: [HikeTracker.Event] = []
        for t in 0...60 {
            events += tracker.ingest(fix(Double(t), speed * Double(t), 0, speed: isMeasured ? speed : nil))
        }
        #expect(events == [.reachedTrail, .offTrail] && tracker.status == .offTrail)
    }

    @Test func besideAClosedPartIsNotOnIt() {
        var tracker = besideClosed()
        for t in 0...12 { tracker.ingest(fix(Double(t), 240, 0, speed: 0)) }
        var events: [HikeTracker.Event] = []
        // 40 m from the closed branch, and 100 m from the open trail.
        for t in 13...72 { events += tracker.ingest(fix(Double(t), 240, 100, speed: 0)) }
        #expect(events.contains(.offTrail))
        #expect(!events.contains(.onClosed))
    }

    @Test func knowsWhichWayTheHikerWalks() {
        var tracker = tracker()
        tracker.ingest(fix(0, 0, 0))
        #expect(tracker.heading == nil)
        // From the places, as these fixes have no direction.
        for t in 1...20 { tracker.ingest(fix(Double(t), Double(t), 0, speed: 1)) }
        #expect(tracker.heading.map { abs($0 - 90) < 1 } == true)
        #expect(tracker.isWalking)
        // Standing still they can turn round, but it stays the way they came from.
        for t in 21...60 { tracker.ingest(fix(Double(t), 20 + Double(t % 3), Double(t % 2) * 3, speed: 0)) }
        #expect(tracker.heading.map { abs($0 - 90) < 30 } == true)
        #expect(!tracker.isWalking)
        var moving = fix(61, 22, 2, speed: 1.2)
        (moving.course, moving.courseAccuracy) = (200, 20)
        tracker.ingest(moving)
        #expect(tracker.heading == 200 && tracker.isWalking)
    }

    @Test func saysOnceThatTheHikerIsBack() {
        var tracker = tracker()
        var backAt: [Double] = []
        // Around the start for a minute, then 200 m out and back, and out again.
        for t in 0..<560 {
            let x = t < 60 ? Double(t % 20) : t < 260 ? Double(t - 60) : t < 460 ? Double(460 - t) : Double(t - 460)
            if tracker.ingest(fix(Double(t), x, 0, speed: 1)).contains(.backAtStart) { backAt.append(Double(t)) }
        }
        // 25 m from it.
        #expect(backAt == [436])
        #expect(!tracker.isBackAtStart && tracker.hasLeftStart)
    }

    @Test func leavingTheTrailAtTheCarIsNoWarning() {
        var tracker = tracker()
        for t in 0..<400 { tracker.ingest(fix(Double(t), t < 200 ? Double(t) : Double(400 - t), 0, speed: 1)) }
        #expect(tracker.isBackAtStart)
        var events: [HikeTracker.Event] = []
        for t in 1...55 { events += tracker.ingest(fix(400 + Double(t), 0, Double(t), speed: 1)) }
        #expect(tracker.status == .offTrail && events.isEmpty)
        // Further on, they have not stopped there.
        for t in 56...70 { events += tracker.ingest(fix(400 + Double(t), 0, Double(t), speed: 1)) }
        #expect(events == [.offTrail])
    }

    @Test func nothingCountsDuringABreak() {
        var tracker = tracker()
        for t in 0...100 { tracker.ingest(fix(Double(t), Double(t), 0, speed: 1)) }
        let walked = tracker.distance
        tracker.pause(at: 101)
        #expect(tracker.status == .paused && tracker.wayBack != nil)
        #expect(tracker.tick(at: 1000) == [])
        // To the car for something, and back to another place on the trail.
        for t in 101...300 { #expect(tracker.ingest(fix(Double(t), 100, Double(t) - 100, speed: 1)) == []) }
        #expect(tracker.end(at: 1000).at == 101)
        tracker.goOn(at: 1000)
        // Meanwhile a closed part can lie between the hiker and the way back from before.
        #expect(tracker.status == .waitingForGPS && tracker.wayBack == nil)
        #expect(tracker.tick(at: 1019) == [])
        // An old fix from the break is not where they are.
        #expect(tracker.ingest(fix(999, 100, 300)) == [])
        for t in 1001...1100 { tracker.ingest(fix(Double(t), Double(t) - 800, 0, speed: 1)) }
        #expect(tracker.status == .onTrail)
        #expect(abs(tracker.distance - walked - 99) < 5, "\(tracker.distance)")
        #expect(tracker.path.count == 2)
        #expect(abs((tracker.wayBack?.length ?? 0) - 300) < 1)
    }

    @Test func aPlaceFromWhileTheAppWasClosedIsNotWhereTheHikerIsNow() {
        var tracker = tracker()
        for t in 0...100 { tracker.ingest(fix(Double(t), Double(t), 0, speed: 1)) }
        tracker.resume(at: 1000)
        let distance = tracker.distance
        tracker.ingest(fix(160, 160, 0, speed: 1))
        #expect(tracker.status == .waitingForGPS && tracker.wayBack == nil)
        #expect(tracker.distance > distance + 50)
        tracker.ingest(fix(1001, 300, 0, speed: 1))
        #expect(tracker.status == .onTrail && tracker.wayBack != nil)
    }

    /// The places that show that the hiker has left the start came while the app was closed.
    @Test func openingTheAppAgainChangesNothingAboutTheHike() {
        let before = (0...55).map { fix(Double($0), Double($0), 0, speed: 1) }
        // Then the hiker is nearly back.
        let now = (0...60).map { fix(1001 + Double($0), max(5, 50 - Double($0)), 0, speed: 1) }
        let after = (56...75).map { fix(Double($0), Double($0), 0, speed: 1) } + now
        var live = tracker()
        var replayed = tracker()
        for fix in before { #expect(live.ingest(fix) == replayed.ingest(fix)) }
        live.resume(at: 1000)
        var events: [HikeTracker.Event] = []
        for fix in after {
            let event = live.ingest(fix)
            #expect(event == replayed.ingest(fix))
            events += event
        }
        #expect(events.contains(.backAtStart) && live.isBackAtStart && replayed.isBackAtStart)
        #expect(live.distance == replayed.distance && live.path == replayed.path)
    }
}
