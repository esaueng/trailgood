import Foundation
import Testing
import TrailKit
import WaterKit

@testable import TrailGoodWatch

/// The app was cut off during a hike.
@MainActor
struct RecoveryTests {
    private let root = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)

    /// A hike of ten minutes that ended without a word `ago` seconds ago.
    /// - Parameter edition: Changes the number of the edition it began on.
    private func cutOff(ago: Double, on edition: (Int) -> Int? = { $0 }) async throws -> HikeRecording {
        let inTheApp = try await Library.inTheApp().open(isHiking: false)
        let hike = try #require(try await inTheApp.hike("cedar-run-nature-trail"))
        let store = HikeStore(root: root)
        let start = Date.now.timeIntervalSince1970 - ago - 600
        let recording = HikeRecording(hike: hike, startedAt: start, edition: edition(inTheApp.number))
        try store.save(recording)
        let writer = try store.writer(for: recording)
        for (i, place) in hike.lines[0].prefix(60).enumerated() {
            writer.append(
                RawFormat.GPSLine(
                    ts: start + Double(i) * 10, lat: place.latitude, lon: place.longitude, alt: 180, hacc: 5, spd: 1))
        }
        #expect(writer.flushAndWait())
        return recording
    }

    /// watchOS says twice at the same time that the app has to go on: at launch, and because of the workout.
    @Test func theHikeGoesOnThoughTheAppIsOpenedTwice() async throws {
        let recording = try await cutOff(ago: 60)
        let model = WatchModel(
            root: root, library: .inTheApp(root: root.appending(path: "Trails")), link: NoPhone(), wire: NoPhone())
        async let first: Void = model.open()
        async let second: Void = model.open()
        _ = await (first, second)
        #expect(model.session?.id == recording.id)
        #expect(model.session?.tracker.distance ?? 0 > 50)
        #expect(HikeStore(root: root).all().map(\.endedAt) == [nil])
        #expect(model.forgotten == nil && model.problem == nil)
        model.discard()
        #expect(HikeStore(root: root).all().isEmpty)
    }

    @Test func aHikeFromLongAgoIsAskedAbout() async throws {
        let recording = try await cutOff(ago: 5 * 3600)
        let model = WatchModel(
            root: root, library: .inTheApp(root: root.appending(path: "Trails")), link: NoPhone(), wire: NoPhone())
        await model.open()
        #expect(model.session == nil && model.forgotten?.id == recording.id)
        await model.finish(recording)
        let saved = HikeStore(root: root).all()
        #expect(saved.count == 1 && saved[0].endedAt != nil)
        #expect(saved[0].distance ?? 0 > 50)
    }

    /// The app was updated in the middle of a hike, and the trails it began on are gone: those of the first version, which
    /// noted no edition, or those there was no room to keep. The same trail can be somewhere else now.
    @Test(arguments: [60, 5 * 3600], [true, false])
    func aHikeOnOtherTrailsIsSavedAndLeadsNobody(ago: Double, isNoted: Bool) async throws {
        let recording = try await cutOff(ago: ago) { isNoted ? $0 - 1 : nil }
        let model = WatchModel(
            root: root, library: .inTheApp(root: root.appending(path: "Trails")), link: NoPhone(), wire: NoPhone())
        await model.open()
        #expect(model.session == nil && model.forgotten == nil)
        #expect(model.problem?.contains("were updated during your hike on \(recording.hikeName)") == true)
        let saved = HikeStore(root: root).all()
        #expect(saved.count == 1 && saved[0].endedAt != nil && saved[0].distance ?? 0 > 50)
        // Nor when it is asked for.
        await model.goOn(with: recording)
        #expect(model.session == nil)
    }

    /// Of an older version, on a trail that isn't in the data any more. It can't go on, but it isn't lost.
    @Test func aHikeOnATrailThatIsGoneIsSaved() async throws {
        var recording = try await cutOff(ago: 60)
        recording.hikeID = "a-trail-of-long-ago"
        try HikeStore(root: root).save(recording)
        let model = WatchModel(
            root: root, library: .inTheApp(root: root.appending(path: "Trails")), link: NoPhone(), wire: NoPhone())
        await model.open()
        #expect(model.session == nil && model.forgotten == nil && model.problem == nil)
        let saved = HikeStore(root: root).all()
        #expect(saved.count == 1 && saved[0].endedAt != nil && saved[0].distance ?? 0 > 50)
    }
}
