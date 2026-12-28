import Foundation
import Testing
import WaterKit

@testable import TrailKit

struct HikeWordsTests {
    private func plain(_ text: String) -> String { text.replacing("\u{00A0}", with: " ") }

    /// A hike of 2.4 miles in 63 minutes on the move, saved as the app does.
    private func recording(in store: HikeStore) throws -> HikeRecording {
        let trail = [Coordinate(latitude: 45, longitude: -83.5), Coordinate(latitude: 45.06, longitude: -83.5)]
        let hike = Hike(
            id: "test", name: "Test", place: "Alpena", shape: .oneWay, trailMiles: 4,
            access: .init(status: .unknown, closedMiles: 0, notes: [], season: []), parking: [], sources: [],
            confidence: .unverified, issues: [], lines: [trail])
        var recording = HikeRecording(hike: hike, startedAt: 0)
        try store.save(recording)
        let writer = try store.writer(for: recording)
        var tracker = HikeTracker(graph: TrailGraph(lines: [trail]), startedAt: 0)
        for second in stride(from: 0.0, to: 3780, by: 5) {
            let fix = GPSFix(
                t: second, latitude: 45 + second * 1.02 / 111_195, longitude: -83.5, horizontalAccuracy: 5,
                speed: 1.02)
            writer.append(
                RawFormat.GPSLine(ts: fix.t, lat: fix.latitude, lon: fix.longitude, hacc: 5, spd: fix.speed))
            tracker.ingest(fix)
        }
        #expect(writer.flushAndWait())
        recording.end(tracker.end(at: 3780))
        try store.save(recording)
        return recording
    }

    @Test func thePaceMileByMile() throws {
        let store = HikeStore(root: URL.temporaryDirectory.appending(path: UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: store.root) }
        let hike = try recording(in: store)
        try Units.$inTest.withValue(UnitsTests.miles) {
            let rows = try store.review(of: hike, over: nil, every: Units.longUnit).rows
            #expect(rows.map { plain($0.title) } == ["Mile 1", "Mile 2", "Last 0.4 mi"])
            #expect(rows[0].pace.hasPrefix("26:") && rows[0].spoken.hasPrefix("Mile 1, 26 minutes "))
            #expect(rows[2].spoken.hasPrefix("Last 0.4 miles, ") && rows.allSatisfy { (0.9...1).contains($0.share) })
        }
        try Units.$inTest.withValue(UnitsTests.kilometers) {
            let rows = try store.review(of: hike, over: nil, every: Units.longUnit).rows
            #expect(rows.map(\.title).prefix(3) == ["Kilometer 1", "Kilometer 2", "Kilometer 3"])
            #expect(rows[0].pace == "3.7" && rows[0].spoken == "Kilometer 1, 3.7 kilometers an hour")
        }
    }

    @Test func whatTheAppHasLearned() {
        let pace = PersonalPace.rule.set(byHand: 3600 / (2.5 * Units.mile))
        func text(_ result: PaceLesson.Result, byHand: Bool = false) -> String {
            Units.$inTest.withValue(UnitsTests.miles) {
                plain(PaceLesson(result: result, pace: pace, isSetByHand: byHand).text)
            }
        }
        #expect(text(.learned(others: 8)) == "Your pace is now 2.5 mph, from this hike and 8 others.")
        #expect(text(.learned(others: 1)).hasSuffix("this hike and 1 other."))
        #expect(text(.learned(others: 0)) == "Your pace is now 2.5 mph, from this hike.")
        #expect(
            text(.learned(others: 2), byHand: true)
                == "You’ve set your pace yourself, so it stays. From this hike and 2 others it would be 2.5 mph.")
    }

    @Test func aYear() {
        var hikes: [HikeRecording] = []
        for distance in [30_000.0, 39_500] {
            let hike = Hike(
                id: "test", name: "Test", place: "", shape: .oneWay, trailMiles: 4,
                access: .init(status: .unknown, closedMiles: 0, notes: [], season: []), parking: [], sources: [],
                confidence: .unverified, issues: [], lines: [])
            var recording = HikeRecording(hike: hike, startedAt: 1_790_000_000)
            recording.end(.init(at: 1_790_003_600, distance: distance))
            hikes.append(recording)
        }
        Units.$inTest.withValue(UnitsTests.miles) {
            let known = HikeYear.all(hikes, climbs: [hikes[0].id: 640, hikes[1].id: 400])
            #expect(known.map { plain($0.text) } == ["2 hikes, 43.2 mi, 3,410 ft up"])
            #expect(HikeYear.all(hikes, climbs: [hikes[0].id: 640]).map { plain($0.text) } == ["2 hikes, 43.2 mi"])
            #expect(HikeYear.all([hikes[0]], climbs: [:]).map { plain($0.text) } == ["1 hike, 18.6 mi"])
            #expect(known.map { plain($0.summary) } == ["2026: 2 hikes, 43.2 mi, 3,410 ft up"])
        }
    }

    @Test func whereThePaceComesFrom() {
        let rule = PersonalPace.rule
        #expect(rule.source.hasPrefix("The usual pace"))
        #expect(rule.set(byHand: 1200).source == "Set by you")
        for units in [UnitsTests.miles, UnitsTests.kilometers] {
            Units.$inTest.withValue(units) {
                #expect(abs(PersonalPace.inAnHour(PersonalPace.fromHour(2.5)) - 2.5) < 1e-9)
            }
        }
    }

    // MARK: All hikes

    @Test func whatCameOfAllHikes() {
        let hike = HikeRecording(
            hike: Hike(
                id: "test", name: "Test", place: "Alpena", shape: .oneWay, trailMiles: 1,
                access: .init(status: .unknown, closedMiles: 0, notes: [], season: []), parking: [], sources: [],
                confidence: .unverified, issues: [], lines: []), startedAt: 0)
        let file = URL(filePath: "/a.gpx")
        #expect(
            HikeStore.Export(files: [file, file], withoutLine: [hike]).text
                == "2 hikes, each in a GPX file with its name, line and times. 1 hike has no line, so it has no file.")
        #expect(HikeStore.Export(files: [file]).text == "1 hike, in a GPX file with its name, line and times.")
        #expect(HikeStore.Export(failed: [hike]).text.contains("Couldn’t save Test on "))
        #expect(DeletedHikes().text == "There was no hike to delete.")
        #expect(DeletedHikes(gone: [hike.id]).text == "1 hike is deleted.")
        let some = DeletedHikes(gone: [UUID(), UUID()], left: [UUID()], maybeInHealth: 1).text
        #expect(some.hasPrefix("2 hikes are deleted. 1 hike couldn’t be deleted. Try again. 1 hike may still be in"))
    }
}
