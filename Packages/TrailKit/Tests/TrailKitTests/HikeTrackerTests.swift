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
        #expect(abs(try #require(tracker.backToStart) - 560) < 1)
    }

    @Test func saysNothingAboutBeingOffTrailBeforeReachingIt() {
        var tracker = tracker()
        for t in 0...60 { #expect(tracker.ingest(fix(Double(t), 0, 300 - Double(t))) == []) }
        #expect(tracker.status == .notReached)
        #expect(tracker.bearingToTrail.map { $0 > 170 && $0 < 190 } == true)
        #expect(tracker.backToStart == nil)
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
            #expect(tracker.backToStart == nil)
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
        #expect(tracker.backToStart != nil)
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
            #expect(tracker.backToStart != nil)
        }
        #expect(warnedAt.count == 2)
        #expect(zip(warnedAt, [150.0, 250]).allSatisfy { abs($0 - $1) <= 1 })
    }

    @Test func saysSoOnAClosedStretchAndGivesNoWayAlongIt() {
        var tracker = besideClosed()
        for t in 0...200 { tracker.ingest(fix(Double(t), Double(t), 0, speed: 1)) }
        for t in 1...100 { tracker.ingest(fix(200 + Double(t), 200, Double(t), speed: 1)) }
        #expect(tracker.status == .onClosed)
        #expect(tracker.backToStart == nil)
        for t in 1...100 { tracker.ingest(fix(300 + Double(t), 200, 100 - Double(t), speed: 1)) }
        for t in 1...30 { tracker.ingest(fix(400 + Double(t), 200 - Double(t), 0, speed: 1)) }
        #expect(tracker.status == .onTrail)
        #expect(abs((tracker.backToStart ?? 0) - 170) < 2)
    }

    @Test func aHikeStartedAtTheJunctionKeepsItsWayBack() {
        // GPS puts the hiker 4 m up the closed branch.
        var tracker = besideClosed()
        tracker.ingest(fix(0, 200, 4, speed: 1))
        #expect(tracker.status == .onTrail)
        for t in 1...100 { tracker.ingest(fix(Double(t), 200 + Double(t), 0, speed: 1)) }
        #expect(abs((tracker.backToStart ?? 0) - 100) < 2)
    }

    @Test func oneBadFixDoesNotEndAClosedStretch() {
        var tracker = besideClosed()
        for t in 0...200 { tracker.ingest(fix(Double(t), Double(t), 0, speed: 1)) }
        for t in 1...15 { tracker.ingest(fix(200 + Double(t), 200, Double(t), speed: 1)) }
        #expect(tracker.status == .onClosed)
        tracker.ingest(fix(216, 212, 4, speed: 1))
        #expect(tracker.status == .onClosed)
        #expect(tracker.backToStart == nil)
        for t in 17...30 { tracker.ingest(fix(200 + Double(t), 200, 15, speed: 1)) }
        #expect(tracker.status == .onClosed)
    }
}
