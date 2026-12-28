import Foundation
import Testing
import WaterKit

@testable import TrailKit

/// A saved hike says the same for good: how far, for how long and where. What the app learns about the hiker, or a newer
/// version of it, changes none of that.
struct ReplayTests {
    /// Hikes with everything that makes counting hard: wander, no speed, gaps, rests, a break, and the drive home. Made
    /// with whole numbers only, so they are the same everywhere.
    static func fixes(_ kind: Int) -> [GPSFix] {
        var fixes: [GPSFix] = []
        var (t, east, north) = (0.0, 0.0, 0.0)
        var seed = UInt64(kind + 1)
        func random() -> Double {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Double(seed >> 40) / Double(1 << 24) - 0.5
        }
        func add(_ speed: Double, seconds: Int, accuracy: Double = 6, measured: Bool = true, every: Int = 1) {
            for second in 0..<seconds {
                t += 1
                east += speed
                north += speed / 4
                guard second % every == 0 else { continue }
                let place = at(east + accuracy * random(), north + accuracy * random())
                fixes.append(
                    GPSFix(
                        t: t, latitude: place.latitude, longitude: place.longitude, altitude: 200 + north / 10,
                        horizontalAccuracy: accuracy, verticalAccuracy: 4,
                        speed: measured ? max(0, speed + random() / 5) : nil))
            }
        }
        add(1.3, seconds: 900)
        switch kind {
        case 0:
            add(0, seconds: 400)
            add(1.1, seconds: 1200)
        case 1:
            add(1.2, seconds: 600, accuracy: 25)
            add(1.2, seconds: 600, accuracy: 12, measured: false)
            add(1.4, seconds: 300, every: 45)
        case 2:
            t += 400
            east += 350
            add(1.5, seconds: 700)
            add(14, seconds: 500)
            add(0.8, seconds: 900)
        default:
            add(0, seconds: 300, accuracy: 30, measured: false)
            add(1.0, seconds: 1500, accuracy: 9)
            add(12, seconds: 300)
        }
        return fixes
    }

    /// Saves one as the app does, with a break in the second half.
    static func save(_ kind: Int, in store: HikeStore, _ change: (inout HikeRecording) -> Void = { _ in }) throws
        -> HikeRecording
    {
        let fixes = fixes(kind)
        var recording = HikeRecording(hike: testHike([[at(0, 0), at(3000, 750)]]), startedAt: 0)
        change(&recording)
        recording.pause(at: 1100.5)
        recording.goOn(at: 1200.5)
        try store.save(recording)
        let writer = try store.writer(for: recording)
        for fix in fixes where !(1100.5..<1200.5).contains(fix.t) {
            writer.append(
                RawFormat.GPSLine(
                    ts: fix.t, lat: fix.latitude, lon: fix.longitude, alt: fix.altitude, hacc: fix.horizontalAccuracy,
                    vacc: fix.verticalAccuracy, spd: fix.speed))
        }
        #expect(writer.flushAndWait())
        try store.close(recording)
        return try #require(store.saved(recording.id))
    }

    /// What the app said of these hikes before it knew a hiker's pace. On the computer that measured them they are the same
    /// to the last bit, and on another one the sines can differ there.
    @Test(arguments: [
        (0, 2606.2007167123156, 2500.0, [118, 135], -9735.767418215635),
        (1, 2955.983386665153, 2371, [123, 31], -5926.885360405791),
        (2, 3061.9960891981837, 3400, [118, 105, 76], -11496.104671018136),
        (3, 2774.794691801812, 2700, [120, 107], -8735.39457804501),
    ])
    func aHikeIsAsLongAsItAlwaysWas(
        kind: Int, distance: Double, end: Double, points: [Int], sum: Double
    ) throws {
        let store = HikeStore(root: try temporaryFolder())
        let hike = try Self.save(kind, in: store)
        #expect(abs(try #require(hike.distance) - distance) < 1e-6)
        #expect(hike.endedAt == end && hike.duration(at: 0) == end - 100)
        let lines = try store.lines(of: hike)
        #expect(lines.map(\.count) == points)
        #expect(abs(lines.joined().reduce(0) { $0 + $1.latitude + $1.longitude } - sum) < 1e-6)
    }

    /// However fast the app thinks the hiker is, and whatever it knows of the hills, only times differ.
    @Test(arguments: 0..<4) func thePaceChangesNothingButTimes(kind: Int) throws {
        let line = [at(0, 0), at(3000, 750)]
        let graph = TrailGraph(lines: [line])
        let plain = try #require(RouteCourse(line, kind: .oneWay))
        var hilly = plain
        hilly.climbBetween = { Climb(up: ($1 - $0) / 10, down: 0) }
        var slow = PersonalPace.rule.set(byHand: 2)
        slow.resting = 0.5
        var trackers = [
            HikeTracker(graph: graph, startedAt: 0, course: plain),
            HikeTracker(graph: graph, startedAt: 0, course: plain, pace: slow),
            HikeTracker(graph: graph, startedAt: 0, course: hilly, pace: slow),
        ]
        var hasTimes = false
        for fix in Self.fixes(kind) {
            let events = trackers.indices.map { trackers[$0].ingest(fix) }
            #expect(events[1] == events[0] && events[2] == events[0])
            for other in trackers.dropFirst() {
                #expect(other.distance.bitPattern == trackers[0].distance.bitPattern)
                #expect(other.movingTime.bitPattern == trackers[0].movingTime.bitPattern)
                #expect(other.status == trackers[0].status && other.currentPace == trackers[0].currentPace)
            }
            if case .on(let a) = trackers[0].onRoute, case .on(let b) = trackers[1].onRoute {
                #expect(a.left == b.left && a.total == b.total && a.isFinished == b.isFinished)
                if let rule = a.time, let own = b.time, a.left > 500 { hasTimes = hasTimes || own > rule * 1.2 }
            }
        }
        #expect(hasTimes)
        for other in trackers.dropFirst() {
            #expect(other.path == trackers[0].path && other.end(at: 1e6) == trackers[0].end(at: 1e6))
            #expect(other.ahead == trackers[0].ahead)
        }
    }

    /// The app is killed and opened again, and has learned something in between.
    @Test func aHikeGoesOnWithThePaceItBeganWith() throws {
        let store = HikeStore(root: try temporaryFolder())
        var hike = testHike([[at(0, 0), at(3000, 750)]])
        hike.route = TrailKit.Route(name: "Up", savedAt: 0, line: [at(0, 0), at(3000, 750)])
        var pace = PersonalPace.rule
        (pace.level, pace.resting, pace.climbing) = (0.1 + 0.7, 1 / 3, 6.1)
        let recording = HikeRecording(hike: hike, startedAt: 0, pace: pace)
        try store.save(recording)
        let writer = try store.writer(for: recording)
        let graph = TrailGraph(hike: hike)
        var live = HikeTracker(graph: graph, startedAt: 0, course: hike.course, pace: pace)
        for fix in Self.fixes(0).prefix(700) {
            writer.append(
                RawFormat.GPSLine(
                    ts: fix.t, lat: fix.latitude, lon: fix.longitude, hacc: fix.horizontalAccuracy, spd: fix.speed))
            live.ingest(fix)
        }
        #expect(writer.flushAndWait())
        let saved = try #require(store.saved(recording.id))
        #expect(saved.pace == pace)
        let again = try store.tracker(of: saved, on: graph, along: hike.course)
        #expect(again.onRoute == live.onRoute && again.onRoute != nil)
        #expect(again.currentPace == live.currentPace && again.averagePace == live.averagePace)
        // On its way to another device too.
        let file = store.root.appending(path: "parcel")
        try store.parcel(of: saved).write(to: file)
        #expect(try HikeParcel(contentsOf: file).recording == saved)
        // A finished hike says nothing about what was learned.
        try store.close(saved)
        let closed = try #require(store.saved(recording.id))
        #expect(closed.pace == nil && closed.movingTime == live.movingTime && closed.distance == live.distance)
    }

    /// As the app wrote it before there was a pace.
    private static let old = """
        {"id":"6B1E1C1A-0B1B-4C53-9C6E-0B7C7C0E2A11","hikeID":"test","hikeName":"Norway Ridge","startedAt":100.25,\
        "endedAt":2500.5,"distance":2606.2007167123156,"pauses":[{"from":1100.5,"to":1200.5}]}
        """

    @Test func aHikeFromBeforeCanBeRead() throws {
        let hike = try JSONDecoder().decode(HikeRecording.self, from: Data(Self.old.utf8))
        #expect(hike.distance == 2606.2007167123156 && hike.duration(at: 0) == 2300.25)
        #expect(hike.pace == nil && hike.movingTime == nil)
    }

    /// What the app before this one reads of a hike.
    private struct Before: Codable {
        struct Pause: Codable { var from: Double, to: Double? }
        var id: UUID
        var hikeID: String
        var hikeName: String
        var startedAt: Double
        var endedAt: Double?
        var distance: Double?
        var pauses: [Pause]?
        var route: TrailKit.Route?
        var healthWorkout: UUID?
        var isWorkoutOfWatch: Bool?
    }

    @Test func anOlderAppCanReadANewHike() throws {
        let store = HikeStore(root: try temporaryFolder())
        let closed = try Self.save(0, in: store)
        let going = HikeRecording(hike: testHike(), startedAt: 5, pace: PersonalPace.rule.set(byHand: 1))
        for hike in [closed, going] {
            let old = try JSONDecoder().decode(Before.self, from: JSONEncoder().encode(hike))
            #expect(old.id == hike.id && old.distance == hike.distance && old.endedAt == hike.endedAt)
        }
    }

    /// A pace from a newer app, or one that is damaged, must not cost the hike.
    @Test(arguments: [#""fast""#, "{}", #"{"level":-3,"climbing":"much","basis":7,"new":1}"#, "[1]"])
    func aPaceThatCannotBeReadIsTheRule(pace: String) throws {
        let text = Self.old.replacing("\"startedAt\"", with: "\"pace\":\(pace),\"startedAt\"")
        let hike = try JSONDecoder().decode(HikeRecording.self, from: Data(text.utf8))
        #expect(hike.pace == .rule)
    }
}
