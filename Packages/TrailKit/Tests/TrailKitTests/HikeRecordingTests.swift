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

    @Test func writesGPXWithAGapAsTwoSegments() throws {
        let xml = HikeGPX.string(name: "Bell & <Falls>", fixes: [line(0), line(1), line(60)].map(\.fix))
        #expect(xml.contains("<name>Bell &amp; &lt;Falls&gt;</name>"))
        #expect(xml.contains("<ele>180.0</ele><time>1970-01-01T00:01:00Z</time>"))
        let document = try XMLDocument(xmlString: xml)
        #expect(try document.nodes(forXPath: "//*[local-name()='trkseg']").count == 2)
        #expect(try document.nodes(forXPath: "//*[local-name()='trkpt']").count == 3)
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
}
