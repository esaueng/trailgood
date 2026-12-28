import Foundation
import Testing
import WaterKit

@testable import TrailKit

/// A hike without a trail.
struct OwnWayTests {
    private typealias Place = (east: Double, north: Double)

    private static let hike = Hike.withoutTrail(named: "Hike")

    /// From place to place at 1 m/s, a fix a second.
    private static func fixes(_ places: [Place], from start: Double = 0) -> [GPSFix] {
        var fixes: [GPSFix] = []
        for (from, to) in zip(places, places.dropFirst()) {
            let length = hypot(to.east - from.east, to.north - from.north)
            for step in 0..<Int(length) {
                let share = Double(step) / length
                fixes.append(
                    fix(
                        start + Double(fixes.count), from.east + share * (to.east - from.east),
                        from.north + share * (to.north - from.north), speed: 1))
            }
        }
        return fixes
    }

    private static func walk(_ places: [Place], on trails: TrailGraph? = nil) -> HikeTracker {
        var tracker = HikeTracker(withoutTrailFrom: 0)
        if let trails { tracker.lookOut(on: trails) }
        for fix in fixes(places) { tracker.ingest(fix) }
        return tracker
    }

    private static func guide(_ tracker: HikeTracker, facing: Double? = nil, wantsWayBack: Bool = false) -> Guidance {
        Guidance(tracker, on: hike, facing: facing, wantsWayBack: wantsWayBack, walksOn: false)
    }

    // MARK: The way back

    @Test func leadsBackTheWayTheHikerCame() throws {
        let tracker = Self.walk([(0, 0), (500, 0), (500, 300)])
        #expect(tracker.status == .onOwnWay)
        // Counted in steps of 10 m, which cut the corner.
        #expect(abs(tracker.distance - 800) < 12)
        #expect(tracker.start == at(0, 0))
        let way = try #require(tracker.wayBack)
        #expect(abs(way.length - 800) < 5)
        #expect(way.line.first == tracker.lastFix?.coordinate && way.line.last == at(0, 0))
        // Round the corner, and not straight across.
        #expect(at(500, 0).distance(to: way.line) < 10)

        // The way back is behind a hiker who walks north.
        let walking = Self.guide(tracker)
        #expect(walking.now == .onOwnWay(toStart: nil))
        #expect(walking.offersWayBack && !walking.showsWayBack && !walking.isAtStart)
        #expect(abs(abs(try #require(walking.turnBack)) - 180) < 1)
        guard case .wayBack(let bearing, _) = Self.guide(tracker, facing: 0, wantsWayBack: true).now else {
            Issue.record("No way back")
            return
        }
        #expect(abs(bearing - 180) < 1)
    }

    @Test func theWayBackLeavesOutALoop() throws {
        // Back at the crossing, 300 m from the start, after 400 m more.
        let tracker = Self.walk([(0, 0), (300, 0), (400, 0), (400, 100), (300, 100), (300, 0), (300, -50)])
        let way = try #require(tracker.wayBack)
        #expect(abs(way.length - 350) < 12)
        #expect(at(400, 100).distance(to: way.line) > 100)
        // On the way back it gets shorter with each step.
        let back = try #require(Self.walk([(0, 0), (500, 0), (200, 0)]).wayBack)
        #expect(abs(back.length - 200) < 20)
    }

    @Test func saysWhenTheHikerIsBack() {
        var tracker = HikeTracker(withoutTrailFrom: 0)
        var events: [HikeTracker.Event] = []
        for fix in Self.fixes([(0, 0), (300, 0), (0, 0)]) { events += tracker.ingest(fix) }
        #expect(events == [.backAtStart])
        #expect(Self.guide(tracker).now == .back)
        #expect(Self.guide(Self.walk([(0, 0), (20, 0)])).isAtStart)
    }

    /// Nobody knows how the hiker came over a wide gap, so it says only where the start is.
    @Test func leadsNobodyOverAGap() throws {
        let first = Self.fixes([(0, 0), (300, 0)])
        var tracker = HikeTracker(withoutTrailFrom: 0)
        for fix in first + Self.fixes([(1000, 0), (1100, 0)], from: 900) { tracker.ingest(fix) }
        #expect(tracker.status == .onOwnWay && tracker.wayBack == nil)
        let guidance = Self.guide(tracker, facing: 0, wantsWayBack: true)
        guard case .onOwnWay(let toStart?) = guidance.now else {
            Issue.record("\(guidance.now)")
            return
        }
        #expect(abs(toStart.distance - 1099) < 2 && abs(toStart.bearing - 270) < 1)
        #expect(abs(try #require(toStart.turn) + 90) < 1)
        #expect(!guidance.offersWayBack && !guidance.showsWayBack && !guidance.isAtStart)

        // A short one, such as in a hollow, is no problem.
        tracker = HikeTracker(withoutTrailFrom: 0)
        for fix in first + Self.fixes([(400, 0), (500, 0)], from: 400) { tracker.ingest(fix) }
        #expect(abs(try #require(tracker.wayBack).length - 499) < 5)
    }

    /// The drive home is no part of the way.
    @Test func leadsNobodyAlongADrive() {
        var tracker = HikeTracker(withoutTrailFrom: 0)
        for fix in Self.fixes([(0, 0), (600, 0)]) { tracker.ingest(fix) }
        var events: [HikeTracker.Event] = []
        for second in 0..<120 {
            events += tracker.ingest(fix(600 + Double(second), 600 + 15 * Double(second), 0, speed: 15))
        }
        #expect(events.contains(.driving))
        #expect(tracker.wayBack == nil)
        #expect(tracker.end(at: 720).distance < 640)
    }

    @Test func waitsForTheFirstFixAndAfterAPause() {
        var tracker = HikeTracker(withoutTrailFrom: 0)
        #expect(tracker.status == .waitingForGPS && tracker.start == nil && tracker.wayBack == nil)
        #expect(Self.guide(tracker).now == .finding)
        for fix in Self.fixes([(0, 0), (200, 0)]) { tracker.ingest(fix) }
        tracker.pause(at: 200)
        #expect(tracker.status == .paused)
        tracker.goOn(at: 500)
        #expect(tracker.status == .waitingForGPS && tracker.wayBack == nil)
        for fix in Self.fixes([(200, 0), (300, 0)], from: 501) { tracker.ingest(fix) }
        #expect(tracker.status == .onOwnWay)
        #expect(abs((tracker.wayBack?.length ?? 0) - 299) < 5)
    }

    // MARK: Closed parts

    /// 1 km of trail to the north, closed in its first half.
    private static let trails = TrailGraph(
        lines: [[at(500, 100), at(500, 1100)]], closed: [[at(500, 100), at(500, 600)]])

    @Test func warnsNearAClosedPart() {
        var tracker = HikeTracker(withoutTrailFrom: 0)
        tracker.lookOut(on: Self.trails)
        var events: [HikeTracker.Event] = []
        for fix in Self.fixes([(0, 0), (500, 0), (500, 60)]) { events += tracker.ingest(fix) }
        #expect(events == [.nearClosed])
        let near = Self.guide(tracker)
        #expect(near.closedNearby.map { abs($0.distance - 41) < 2 && abs($0.bearing) < 1 } == true)
        #expect(tracker.hasClosedPart && !tracker.isAllClosed)
        #expect(near.wayBack != nil)

        for fix in Self.fixes([(500, 60), (500, 200)], from: 560) { events += tracker.ingest(fix) }
        #expect(events == [.nearClosed, .onClosed])
        #expect(tracker.status == .onClosed && tracker.wayBack == nil)
        #expect(Self.guide(tracker, wantsWayBack: true).now == .onClosed)
    }

    /// On an open trail that crosses a closed one, or runs next to it, nobody is on the closed one.
    @Test func anOpenTrailNextToAClosedOneIsOpen() {
        let closed = [at(300, -500), at(300, 15), at(600, 15), at(600, 500)]
        let trails = TrailGraph(lines: [closed, [at(0, 0), at(300, 0), at(1000, 0)]], closed: [closed])
        var tracker = HikeTracker(withoutTrailFrom: 0)
        tracker.lookOut(on: trails)
        var events: [HikeTracker.Event] = []
        for fix in Self.fixes([(0, 0), (900, 0)]) { events += tracker.ingest(fix) }
        #expect(events == [.nearClosed] && tracker.status == .onOwnWay)
        #expect(abs((tracker.wayBack?.length ?? 0) - 899) < 5)
        // Away from that trail it is the closed one that counts.
        #expect(Self.walk([(0, 0), (0, -300), (900, -300)], on: trails).wayBack == nil)
    }

    /// Also when the closures come only after the hiker has crossed one.
    @Test func leadsNobodyBackOverAClosedPart() {
        let places: [Place] = [(0, 0), (300, 0), (300, 300), (700, 300)]
        let after = Self.walk(places, on: Self.trails)
        #expect(after.status == .onOwnWay && after.wayBack == nil)
        guard case .onOwnWay(.some) = Self.guide(after).now else {
            Issue.record("Doesn’t say where the start is")
            return
        }
        var later = Self.walk(places)
        #expect(later.wayBack != nil)
        later.lookOut(on: Self.trails)
        #expect(later.wayBack == nil)
        later.lookOut(on: TrailGraph(lines: []))
        #expect(later.wayBack != nil && !later.hasClosedPart)
    }

    /// What is around the hiker comes when it comes, and may not change what is saved.
    @Test(arguments: 0..<4) func theTrailsAroundChangeNoNumber(kind: Int) {
        var trackers = [HikeTracker(withoutTrailFrom: 0), HikeTracker(withoutTrailFrom: 0)]
        let closed = [at(0, 40), at(3000, 790)]
        for (count, fix) in ReplayTests.fixes(kind).enumerated() {
            if count % 300 == 100 { trackers[1].lookOut(on: TrailGraph(lines: [closed], closed: [closed])) }
            for index in trackers.indices { trackers[index].ingest(fix) }
            #expect(trackers[0].distance.bitPattern == trackers[1].distance.bitPattern)
            #expect(trackers[0].movingTime.bitPattern == trackers[1].movingTime.bitPattern)
        }
        #expect(trackers[0].path == trackers[1].path && !trackers[0].path.isEmpty)
        #expect(trackers[0].end(at: 1e6) == trackers[1].end(at: 1e6))
    }

    /// The parts of the way that are followed once are the same as all of it followed at the end.
    @Test(arguments: 0..<4) func theWayBackIsTheSameHoweverItCame(kind: Int) {
        var tracker = HikeTracker(withoutTrailFrom: 0)
        for (count, fix) in ReplayTests.fixes(kind).enumerated() {
            tracker.ingest(fix)
            guard count % 50 == 0 else { continue }
            var again = tracker
            again.lookOut(on: TrailGraph(lines: []))
            #expect(again.wayBack?.length == tracker.wayBack?.length && again.wayBack?.line == tracker.wayBack?.line)
        }
    }

    // MARK: Saved

    @Test func aHikeIsSavedAndGoesOnOnAnyTrails() async throws {
        let store = HikeStore(root: try temporaryFolder())
        let recording = HikeRecording(hike: Self.hike, startedAt: 0, edition: 1)
        #expect(recording.hasNoTrail && !HikeRecording(hike: testHike(), startedAt: 0).hasNoTrail)
        try store.save(recording)
        #expect(store.all() == [recording])
        let writer = try store.writer(for: recording)
        var live = HikeTracker(withoutTrailFrom: 0)
        for fix in Self.fixes([(0, 0), (400, 0), (400, 200)]) {
            writer.append(
                RawFormat.GPSLine(
                    ts: fix.t, lat: fix.latitude, lon: fix.longitude, hacc: fix.horizontalAccuracy, spd: fix.speed))
            live.ingest(fix)
        }
        #expect(writer.flushAndWait())
        let again = try store.tracker(of: recording, on: TrailGraph(lines: []))
        #expect(again.hasNoTrail && again.status == .onOwnWay)
        #expect(again.distance == live.distance && again.path == live.path)
        #expect(again.wayBack?.line == live.wayBack?.line && again.wayBack != nil)

        let newer = try await Self.edition { $0.number = 2 }
        #expect(newer.number == 2 && recording.began(on: newer))
        #expect(!HikeRecording(hike: testHike(), startedAt: 0, edition: 1).began(on: newer))
    }

    // MARK: Around the hiker

    private static func edition(_ change: (inout MadeUpEdition) -> Void) async throws -> Edition {
        try await Phone(.make(change)).library().open(isHiking: false)
    }

    /// "a" is closed and 1 km to the east; "b" is far away; the land of "c" may be private.
    @Test func knowsTheTrailsAroundThePlace() async throws {
        let edition = try await Self.edition {
            $0.lines = [
                "a": [at(1000, 0), at(2000, 0)], "b": [at(60_000, 0), at(61_000, 0)], "c": [at(-500, 0), at(-900, 0)],
            ]
            $0.closed = ["a"]
            $0.land = ["c": "no_public_owner_found"]
        }
        let around = try await edition.surroundings(of: at(0, 0))
        #expect(around.place == "Somewhere" && around.middle == at(0, 0) && around.graph.hasClosed)
        #expect(around.graph.isShut(at: at(1500, 10), within: 25) && !around.graph.isShut(at: at(-700, 0), within: 25))

        // The app's map has the trails already.
        let onMap = around.hike(named: "Hike", withTrails: false)
        #expect(onMap.hasNoTrail && onMap.lines.isEmpty && onMap.privateLand == nil)
        #expect(onMap.lines(.closed).count == 1 && onMap.access.asOf != nil)
        let alone = around.hike(named: "Hike", withTrails: true)
        #expect(alone.lines.count == 2 && alone.privateLand != nil)

        let nowhere = try await edition.surroundings(of: at(300_000, 0))
        #expect(nowhere.place == nil && !nowhere.graph.hasClosed)
        #expect(nowhere.hike(named: "Hike", withTrails: true).lines.isEmpty)
    }

    @Test func seenFromFarOffATrailIsOnlyWhereItComesBy() async throws {
        let edition = try await Self.edition {
            $0.lines = [
                "a": [at(100, 0), at(200, 0)], "b": [at(9000, 0), at(12_000, 0)],
                "c": [at(-50_000, 0), at(-51_000, 0)],
            ]
        }
        #expect(try await edition.surroundings(of: at(0, 0)).hike(named: "", withTrails: true).lines.count == 1)
        #expect(try await edition.surroundings(of: at(3000, 0)).hike(named: "", withTrails: true).lines.count == 2)
        let closer = try await edition.surroundings(of: at(3000, 0), within: 3000)
        #expect(closer.reach == 3000 && closer.hike(named: "", withTrails: true).lines.count == 1)
    }
}
