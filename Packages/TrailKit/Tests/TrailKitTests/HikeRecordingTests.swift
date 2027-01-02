import Foundation
import Testing
import WaterKit

@testable import TrailKit

struct HikeRecordingTests {
    private func line(_ t: Double, accuracy: Double = 5) -> RawFormat.GPSLine {
        let place = at(t, 0)
        return RawFormat.GPSLine(ts: t, lat: place.latitude, lon: place.longitude, alt: 180, hacc: accuracy, spd: 1)
    }

    @Test func aHikeCutOffMidWriteGoesOn() throws {
        let store = HikeStore(root: try temporaryFolder())
        let recording = HikeRecording(hike: testHike(), startedAt: 0)
        try store.save(recording)
        let first = try store.writer(for: recording)
        for t in 0..<10 { first.append(line(Double(t))) }
        first.flushAndWait()
        // The start of a second block, as if the phone died while writing it.
        let url = store.folder(of: recording).appending(path: "gps.ndjson.gz")
        let whole = try Data(contentsOf: url)
        try (whole + whole.prefix(20)).write(to: url)

        let again = try store.writer(for: recording)
        for t in 10..<20 { again.append(line(Double(t))) }
        #expect(again.flushAndWait())
        #expect(try store.fixes(of: recording).map(\.t) == (0..<20).map(Double.init))
        #expect(store.all() == [recording])
    }

    /// It stays with the hike, and is in no other. An app that doesn't know of it reads the rest.
    @Test func aLostTrailIsNotedOnlyWhereItIsLost() throws {
        let store = HikeStore(root: try temporaryFolder())
        var hike = HikeRecording(hike: testHike(), startedAt: 0, edition: 3)
        hike.beginStretch(by: .watch, after: 0)
        #expect(!String(decoding: try JSONEncoder().encode(hike), as: UTF8.self).contains("hasLostTrail"))
        #expect(!hike.hasNoTrail && hike.hasLostTrail == nil)
        let lost = hike.withoutTrail
        try store.save(lost)
        #expect(store.saved(hike.id) == lost && lost.hasLostTrail == true && lost.hasNoTrail)
        #expect(lost.goingOn(with: nil).hasLostTrail == true)
        // What the other device says of the hike doesn't touch it.
        var taken = lost
        taken.take(hike.outline(fixes: 0))
        #expect(taken.hasLostTrail == true)
        #expect(HikeRecording(hike: .withoutTrail(named: "Hike"), startedAt: 0).hasLostTrail == nil)
        // Replayed it is a hike without a trail like any other.
        let fixes = (0..<100).map { line(Double($0)).fix }
        let own = HikeRecording(hike: .withoutTrail(named: "Hike"), startedAt: 0)
        #expect(HikeStore.replay(fixes, of: lost).distance == HikeStore.replay(fixes, of: own).distance)
    }

    @Test func writesGPXWithAGapAsTwoSegments() throws {
        let xml = HikeGPX.string(name: "Bell & <Falls>", fixes: [line(0), line(1), line(60)].map(\.fix))
        #expect(xml.contains("<name>Bell &amp; &lt;Falls&gt;</name>"))
        #expect(xml.contains("<ele>180.0</ele><time>1970-01-01T00:01:00Z</time>"))
        let document = try XMLDocument(xmlString: xml)
        #expect(try document.nodes(forXPath: "//*[local-name()='trkseg']").count == 2)
        #expect(try document.nodes(forXPath: "//*[local-name()='trkpt']").count == 3)
    }

    /// To share where a hike went and not when.
    @Test func writesGPXWithoutTimes() throws {
        let fixes = [line(0), line(1), line(60)].map(\.fix)
        let xml = HikeGPX.string(name: "Bell", fixes: fixes, hasTimes: false)
        #expect(!xml.contains("time") && !xml.contains("1970"))
        let document = try XMLDocument(xmlString: xml)
        // Still two parts, as nobody knows the way between them.
        #expect(try document.nodes(forXPath: "//*[local-name()='trkseg']").count == 2)
        #expect(try document.nodes(forXPath: "//*[local-name()='trkpt']").count == 3)
        #expect(try RouteFile.read(Data(xml.utf8)).line.count == 2)
    }

    @Test func drawsAGapAsTwoLines() throws {
        let store = HikeStore(root: try temporaryFolder())
        let recording = HikeRecording(hike: testHike(), startedAt: 0)
        try store.save(recording)
        #expect(try store.lines(of: recording).isEmpty)
        let writer = try store.writer(for: recording)
        for t in 0...100 { writer.append(line(Double(t))) }
        writer.append(line(120, accuracy: 500))
        for t in 200...250 { writer.append(line(Double(t))) }
        // Alone after a gap, which is no line.
        writer.append(line(400))
        #expect(writer.flushAndWait())
        let lines = try store.lines(of: recording)
        #expect(lines.count == 2)
        #expect(lines.map { $0[0] } == [at(0, 0), at(200, 0)])
        #expect(lines.map { $0[$0.count - 1].distance(to: $0[0]) }.elementsEqual([100, 50]) { abs($0 - $1) <= 10 })
    }

    @Test func drawsNoDriveBetweenTwoWalks() throws {
        let store = HikeStore(root: try temporaryFolder())
        let recording = HikeRecording(hike: testHike(), startedAt: 0)
        try store.save(recording)
        let writer = try store.writer(for: recording)
        func add(_ t: Double, _ east: Double, speed: Double) {
            let place = at(east, 0)
            writer.append(
                RawFormat.GPSLine(ts: t, lat: place.latitude, lon: place.longitude, hacc: 5, spd: speed))
        }
        // 600 m on foot, 6 km by car, and 600 m on foot again.
        for t in 0...400 { add(Double(t), 1.5 * Double(t), speed: 1.5) }
        for t in 1...400 { add(400 + Double(t), 600 + 15 * Double(t), speed: 15) }
        for t in 1...400 { add(800 + Double(t), 6600 + 1.5 * Double(t), speed: 1.5) }
        #expect(writer.flushAndWait())
        let drive = at(700, 0).longitude...at(6500, 0).longitude
        let lines = try store.lines(of: recording)
        #expect(lines.count == 2)
        #expect(!lines.joined().contains { drive.contains($0.longitude) })
        #expect(!lines.contains { $0[0].longitude < drive.lowerBound && $0[$0.count - 1].longitude > drive.upperBound })
    }

    @Test func aHikeThatCannotGoOnIsClosedAtItsLastFix() throws {
        let store = HikeStore(root: try temporaryFolder())
        let recording = HikeRecording(hike: testHike(), startedAt: 0)
        try store.save(recording)
        let writer = try store.writer(for: recording)
        for t in 0...100 { writer.append(line(Double(t))) }
        writer.flushAndWait()
        try store.close(recording)
        let closed = try #require(store.all().first)
        #expect(closed.endedAt == 100)
        #expect(abs(try #require(closed.distance) - 100) < 6)
        #expect(try store.fixes(of: closed).count == 101)
    }

    @Test func aHikeEndsAtItsLastSavedFixHoweverRough() throws {
        let store = HikeStore(root: try temporaryFolder())
        let recording = HikeRecording(hike: testHike(), startedAt: 0)
        try store.save(recording)
        let writer = try store.writer(for: recording)
        for t in 0...100 { writer.append(line(Double(t))) }
        for t in 101...400 { writer.append(line(Double(t), accuracy: 45)) }
        writer.flushAndWait()
        try store.close(recording)
        #expect(store.all().first?.endedAt == 400)
    }

    @Test func onlyAHikeCutOffJustNowGoesOnByItself() throws {
        let store = HikeStore(root: try temporaryFolder())
        let recording = HikeRecording(hike: testHike(), startedAt: 0)
        try store.save(recording)
        #expect(try store.isRecent(recording, at: 3600))
        #expect(try !store.isRecent(recording, at: 3601))
        let writer = try store.writer(for: recording)
        for t in 0...100 { writer.append(line(Double(t))) }
        writer.flushAndWait()
        #expect(try store.isRecent(recording, at: 3700))
        #expect(try !store.isRecent(recording, at: 7 * 86400))
    }

    @Test func aForgottenHikeEndsBeforeTheDriveHome() throws {
        let store = HikeStore(root: try temporaryFolder())
        let recording = HikeRecording(hike: testHike(), startedAt: 0)
        try store.save(recording)
        let writer = try store.writer(for: recording)
        for t in 0...500 { writer.append(line(Double(t))) }
        for t in 501...1000 {
            let place = at(500 + 15 * Double(t - 500), 0)
            writer.append(
                RawFormat.GPSLine(ts: Double(t), lat: place.latitude, lon: place.longitude, hacc: 5, spd: 15))
        }
        writer.flushAndWait()
        try store.close(recording)
        let closed = try #require(store.all().first)
        // The first seconds of a drive can be a run.
        #expect(abs(try #require(closed.endedAt) - 502) <= 5)
        #expect(abs(try #require(closed.distance) - 500) < 20)
        // Home is not in what is shared, but nothing is deleted.
        #expect(try store.track(of: closed).last?.t == closed.endedAt)
        #expect(try store.fixes(of: closed).count == 1001)
    }

    @Test func sharesOnlyTheHikeAndNoRoughFixes() throws {
        let store = HikeStore(root: try temporaryFolder())
        var recording = HikeRecording(hike: testHike(), startedAt: 10)
        recording.endedAt = 30
        try store.save(recording)
        let writer = try store.writer(for: recording)
        for t in 0...40 { writer.append(line(Double(t), accuracy: t == 20 ? 90 : 5)) }
        writer.flushAndWait()
        #expect(try store.track(of: recording).map(\.t) == (10...30).filter { $0 != 20 }.map(Double.init))
    }

    /// Killed after the GPS file was made, with none or only some of its first header written.
    @Test(arguments: [0, 1, 5, 9, 10]) func aHikeCutOffInItsFirstWriteIsNotLost(bytes: Int) throws {
        let store = HikeStore(root: try temporaryFolder())
        func cutOff() throws -> HikeRecording {
            let recording = HikeRecording(hike: testHike(), startedAt: 50)
            try store.save(recording)
            try Gzip.compress(Data("{}\n".utf8)).prefix(bytes)
                .write(to: store.folder(of: recording).appending(path: "gps.ndjson.gz"))
            return recording
        }
        let closed = try cutOff()
        try store.close(closed)
        #expect(store.all().first?.endedAt == 50)

        let resumed = try cutOff()
        let writer = try store.writer(for: resumed)
        #expect(try store.fixes(of: resumed).isEmpty)
        writer.append(line(60))
        #expect(writer.flushAndWait())
        #expect(try store.fixes(of: resumed).map(\.t) == [60])
    }

    @Test func aHikeWithBreaksReplaysTheSame() throws {
        let store = HikeStore(root: try temporaryFolder())
        let graph = TrailGraph(hike: testHike())
        var recording = HikeRecording(hike: testHike(), startedAt: 0)
        var live = HikeTracker(graph: graph, startedAt: 0)
        try store.save(recording)
        let writer = try store.writer(for: recording)
        func walk(_ times: ClosedRange<Int>) {
            for t in times {
                writer.append(line(Double(t)))
                live.ingest(line(Double(t)).fix)
            }
        }
        for (walked, breakEnds) in [(0...100, 200.0), (201...300, 301), (302...400, 900)] {
            walk(walked)
            let now = Double(walked.upperBound) + 0.5
            recording.pause(at: now)
            live.pause(at: now)
            recording.goOn(at: breakEnds)
            live.goOn(at: breakEnds)
        }
        walk(901...950)
        recording.pause(at: 951)
        live.pause(at: 951)
        #expect(writer.flushAndWait())
        try store.save(recording)
        #expect(store.all() == [recording])

        let again = try store.tracker(of: recording, on: graph)
        #expect(again.status == .paused)
        #expect(again.distance == live.distance && again.path == live.path)
        #expect(again.wayBack == live.wayBack)
        #expect(abs(live.distance - 344) < 12, "\(live.distance)")

        // The time stands still in a break, and a hike that ends in one ended when it began.
        #expect(recording.duration(at: 5000) == 951 - 99.5 - 0.5 - 499.5)
        try store.close(recording)
        let closed = try #require(store.all().first)
        #expect(closed.endedAt == 951 && closed.duration(at: 5000) == recording.duration(at: 951))
        #expect(closed.distance == live.distance)
        #expect(try store.lines(of: closed) == live.path.filter { $0.count >= 2 })
    }

    /// Core Location can start again with a place from before the break, further on than the last one saved.
    @Test func aFixFromBeforeABreakIsNotSavedAfterIt() {
        var recording = HikeRecording(hike: testHike(), startedAt: 0)
        #expect(recording.takes(fix(100, 100, 0)))
        recording.pause(at: 110)
        #expect(!recording.takes(fix(108, 108, 0)) && !recording.takes(fix(112, 112, 0)))
        recording.goOn(at: 130)
        #expect(!recording.takes(fix(108, 108, 0)) && !recording.takes(fix(120, 112, 0)))
        #expect(recording.takes(fix(130, 112, 0)))
    }

    /// It goes on with the route it began with, also when that was changed or deleted meanwhile.
    @Test func keepsTheRouteItFollows() throws {
        let store = HikeStore(root: try temporaryFolder())
        var hike = testHike()
        let plain = try JSONEncoder().encode(HikeRecording(hike: hike, startedAt: 100))
        #expect(!String(decoding: plain, as: UTF8.self).contains("route"))
        #expect(try JSONDecoder().decode(HikeRecording.self, from: plain).route == nil)
        hike.route = Route(name: "Evening walk", savedAt: 7, line: [at(0, 0), at(500, 0)])
        try store.save(HikeRecording(hike: hike, startedAt: 100))
        #expect(store.all().first?.route == hike.route)
    }

    /// After a restart it is as far along as before.
    @Test func aHikeAlongARouteReplaysTheSame() throws {
        let store = HikeStore(root: try temporaryFolder())
        var hike = testHike()
        hike.route = Route(name: "Out and back", savedAt: 7, line: [at(0, 0), at(700, 0), at(0, 0)])
        var recording = HikeRecording(hike: hike, startedAt: 0)
        try store.save(recording)
        let writer = try store.writer(for: recording)
        let graph = TrailGraph(hike: hike)
        var live = HikeTracker(graph: graph, startedAt: 0, course: hike.course)
        func walk(_ seconds: ClosedRange<Int>) {
            for second in seconds {
                let east = second <= 700 ? second : 1400 - second
                let line = RawFormat.GPSLine(
                    ts: Double(second), lat: at(Double(east), 0).latitude, lon: at(Double(east), 0).longitude, hacc: 5,
                    spd: 1)
                if recording.takes(line.fix) {
                    writer.append(line)
                    live.ingest(line.fix)
                }
            }
        }
        walk(0...300)
        recording.pause(at: 300.5)
        live.pause(at: 300.5)
        recording.goOn(at: 301)
        live.goOn(at: 301)
        walk(301...1000)
        #expect(writer.flushAndWait())
        try store.save(recording)

        let again = try store.tracker(of: recording, on: graph, along: hike.course)
        #expect(again.onRoute == live.onRoute && again.ahead == live.ahead && again.distance == live.distance)
        guard case .on(let place) = again.onRoute else {
            Issue.record("Lost its place")
            return
        }
        #expect(abs(place.left - 400) < 15)
        // Followed or not, the hike itself is the same.
        let plain = try store.tracker(of: recording, on: graph)
        #expect(plain.onRoute == nil && plain.distance == again.distance && plain.path == again.path)
        #expect(plain.wayBack == again.wayBack)
    }

    @Test func readsAHikeFromBeforeThereWereBreaks() throws {
        let json = #"{"id":"6F1D9A60-0000-4000-8000-000000000000","hikeID":"a","hikeName":"A","startedAt":5,"endedAt":65}"#
        let recording = try JSONDecoder().decode(HikeRecording.self, from: Data(json.utf8))
        #expect(!recording.isPaused && recording.duration(at: 1000) == 60)
    }
}
