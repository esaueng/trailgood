import Foundation
import Testing
import WaterKit

@testable import TrailKit

struct HikeReviewTests {
    private let store: HikeStore
    private static let trail = [at(0, 0), at(4000, 0)]

    init() throws { store = HikeStore(root: try temporaryFolder()) }

    /// Up 100 m in the first kilometre, down again in the second, and level from there.
    private static func hill(_ east: Double) -> Double {
        200 + (east < 1000 ? east / 10 : east < 2000 ? 200 - east / 10 : 0)
    }
    private static let heights = TrailHeights(lines: [trail], text: ground([trail], hill))

    /// Walks east along the trail, a fix every 5 s.
    ///
    /// - Parameters:
    ///   - speed: By metres east, m/s.
    ///   - north: How far beside the trail, m.
    ///   - height: What GPS says, with its accuracy.
    private func walk(
        _ metres: Double, speed: (Double) -> Double = { _ in 1.25 }, north: (Double) -> Double = { _ in 4 },
        rest: (at: Double, time: Double)? = nil, height: (Double) -> (Double, accuracy: Double)? = { _ in nil }
    ) throws -> HikeRecording {
        var hike = HikeRecording(hike: testHike([Self.trail]), startedAt: 1000)
        try store.save(hike)
        var fixes: [GPSFix] = []
        var (t, east, hasRested) = (1000.0, 0.0, false)
        func add(_ speed: Double) {
            var fix = fix(t, east, north(east), speed: speed)
            if let (height, accuracy) = height(east) { (fix.altitude, fix.verticalAccuracy) = (height, accuracy) }
            fixes.append(fix)
            t += 5
        }
        while east <= metres {
            add(speed(east))
            if let rest, !hasRested, east >= rest.at {
                hasRested = true
                for _ in 0..<Int(rest.time / 5) { add(0) }
            }
            east += speed(east) * 5
        }
        let writer = try store.writer(for: hike)
        for fix in fixes { writer.append(Self.line(fix)) }
        #expect(writer.flushAndWait())
        let tracker = store.replay(fixes, of: hike)
        hike.end(tracker.end(at: t))
        try store.save(hike)
        return hike
    }

    private static func line(_ fix: GPSFix) -> RawFormat.GPSLine {
        RawFormat.GPSLine(
            ts: fix.t, lat: fix.latitude, lon: fix.longitude, alt: fix.altitude, hacc: fix.horizontalAccuracy,
            vacc: fix.verticalAccuracy, spd: fix.speed)
    }

    // MARK: Mile by mile

    @Test func eachPartHasItsPaceWithoutTheBreaks() throws {
        // Slower in the second kilometre, with a rest of ten minutes in it.
        let hike = try walk(2400, speed: { (1000..<2000).contains($0) ? 1 : 1.25 }, rest: (1500, 600))
        let review = try store.review(of: hike, over: nil, every: 1000)
        let parts = review.parts
        #expect(parts.map(\.isWhole) == [true, true, false] && parts.map(\.from) == [0, 1000, 2000])
        #expect(abs(parts[0].pace - 0.8) < 0.02 && abs(parts[1].pace - 1) < 0.03 && abs(parts[2].pace - 0.8) < 0.04)
        #expect(abs(parts[2].to - hike.distance!) < 1)
        // Together they are the hike, as it is saved.
        #expect(abs(parts.reduce(0) { $0 + $1.time } - hike.movingTime!) < 1)
        #expect(abs(review.pace! - hike.movingTime! / hike.distance!) < 0.001)
        // A mile is longer.
        #expect(try store.review(of: hike, over: nil, every: 1609.344).parts.map(\.isWhole) == [true, false])
    }

    @Test func aLastBitHasNoPaceOfItsOwn() throws {
        let hike = try walk(1060)
        #expect(try store.review(of: hike, over: nil, every: 1000).parts.count == 1)
        let short = try walk(30)
        let review = try store.review(of: short, over: Self.heights, every: 1000)
        #expect(review.parts.isEmpty && review.pace == nil && review.climb == nil)
        var none = HikeRecording(hike: testHike(), startedAt: 0)
        none.end(.init(at: 10, distance: 0))
        try store.save(none)
        #expect(try store.review(of: none, over: nil, every: 1000) == HikeReview(parts: [], pace: nil, climb: nil))
    }

    // MARK: Up and down

    @Test func theTrailsKnowHowMuchItClimbed() throws {
        // GPS says something else, and beside the trail it wanders.
        let hike = try walk(3000, north: { 8 * sin($0 / 60) }, height: { _ in (900, 4) })
        let climb = try #require(try store.review(of: hike, over: Self.heights, every: 1000).climb)
        // As on the page of the trail, where the top is a little rounded.
        let walk = try #require(ElevationProfile(along: [at(0, 0), at(3000, 0)], over: Self.heights))
        #expect(climb.source == .trails && abs(climb.up - walk.climb) <= 3 && abs(climb.down - walk.descent) <= 3)
    }

    @Test func gpsIsOnlyAskedWhereTheTrailsAreNotKnown() throws {
        func climb(_ over: TrailHeights?, _ height: @escaping (Double) -> (Double, accuracy: Double)?) throws
            -> HikeReview.Climbed?
        {
            try store.review(of: try walk(3000, height: height), over: over, every: 1000).climb
        }
        // It wanders by a few metres.
        let good = try #require(try climb(nil) { (Self.hill($0) + 2 * sin($0 / 35), 4) })
        #expect(good.source == .gps && abs(good.up - 100) <= 8 && abs(good.down - 100) <= 8, "\(good)")
        let flat = try #require(try climb(nil) { (200 + 2 * sin($0 / 35), 4) })
        #expect(flat.up == 0 && flat.down == 0)
        // Too rough, not everywhere, or none at all.
        #expect(try climb(nil) { (Self.hill($0), 13) } == nil)
        #expect(try climb(nil) { $0 < 2000 || $0 > 2300 ? (Self.hill($0), 4) : nil } == nil)
        #expect(try climb(nil) { _ in nil } == nil)
        // A short gap is no matter.
        #expect(try climb(nil) { $0 < 2000 || $0 > 2100 ? (Self.hill($0), 4) : nil } != nil)
    }

    @Test func offTheTrailItsHeightsSayNothing() throws {
        let hike = try walk(3000, north: { $0 > 1000 && $0 < 2000 ? 300 : 4 })
        #expect(try store.review(of: hike, over: Self.heights, every: 1000).climb == nil)
    }

    @Test func theClimbIsKeptAndFoundAgainWithNewerTrails() throws {
        let hike = try walk(3000)
        let file = store.folder(of: hike).appending(path: "climb.json")
        #expect(try store.climb(of: hike, over: nil) == nil && FileManager.default.fileExists(atPath: file.path))
        // Now the trails have heights.
        let climb = try #require(try store.climb(of: hike, over: Self.heights))
        #expect(climb.source == .trails)
        // From here on nobody reads the recording for it.
        let gps = store.folder(of: hike).appending(path: RawFormat.Stream.gps.gzippedFileName)
        try FileManager.default.removeItem(at: gps)
        #expect(try store.climb(of: hike, over: nil) == climb && store.climb(of: hike, over: Self.heights) == climb)
        // A damaged file is made again.
        try Data("{".utf8).write(to: file)
        #expect(try store.climb(of: hike, over: Self.heights) == nil)
        // A deleted hike doesn't come back by that.
        try store.delete(hike)
        _ = try? store.climb(of: hike, over: Self.heights)
        #expect(!store.hasFolder(hike.id))
    }

    // MARK: A year

    @Test func aYearHasItsClimbOnlyWhenAllAreKnown() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "America/Detroit"))
        func hike(_ date: String, _ distance: Double) throws -> HikeRecording {
            let start = try #require(Date(timestamp: date)).timeIntervalSince1970
            var hike = HikeRecording(hike: testHike(), startedAt: start)
            hike.end(.init(at: start + 3600, distance: distance))
            return hike
        }
        // The first is still in the old year where the hiker is.
        let hikes = [
            try hike("2027-01-01T03:00:00Z", 1000), try hike("2027-01-02T15:00:00Z", 2000),
            try hike("2027-06-01T15:00:00Z", 3000),
        ]
        let going = HikeRecording(hike: testHike(), startedAt: hikes[2].startedAt)
        var climbs = [hikes[0].id: 50.0, hikes[1].id: 20]
        let years = HikeYear.all(hikes + [going], climbs: climbs, calendar: calendar)
        #expect(years.map(\.year) == [2027, 2026] && years.map(\.hikes) == [2, 1])
        #expect(years.map(\.distance) == [5000, 1000] && years.map(\.climb) == [nil, 50])
        climbs[hikes[2].id] = 0
        #expect(HikeYear.all(hikes, climbs: climbs, calendar: calendar).first?.climb == 20)
        #expect(HikeYear.all([going], climbs: [:]).isEmpty)
    }
}
