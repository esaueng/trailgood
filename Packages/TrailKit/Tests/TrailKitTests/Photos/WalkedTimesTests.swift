import Foundation
import Testing
import WaterKit

@testable import TrailKit

/// Where on a hike a photo was taken, by its time or by its own place.
struct WalkedTimesTests {
    private let store: HikeStore
    private static let start = 1_766_000_000.0

    init() throws { store = HikeStore(root: try temporaryFolder()) }

    /// - Parameter pauses: From and to, s since the start, as all times here.
    private func times(
        _ fixes: [GPSFix], pauses: [(Double, Double)] = [], end: Double? = nil
    ) throws -> WalkedTimes {
        var hike = HikeRecording(hike: testHike([[at(0, 0), at(9000, 0)]]), startedAt: Self.start)
        for (from, to) in pauses {
            hike.pause(at: Self.start + from)
            hike.goOn(at: Self.start + to)
        }
        try store.save(hike)
        let writer = try store.writer(for: hike)
        for fix in fixes {
            writer.append(
                RawFormat.GPSLine(
                    ts: Self.start + fix.t, lat: fix.latitude, lon: fix.longitude, hacc: fix.horizontalAccuracy,
                    spd: fix.speed))
        }
        #expect(writer.flushAndWait())
        let over = Self.start + (end ?? fixes.last?.t ?? 0)
        hike.end(store.replay(try store.fixes(of: hike), of: hike).end(at: over))
        try store.save(hike)
        return try #require(store.times(of: hike.id)?.times)
    }

    /// East at 1.25 m/s, a fix every 2 s.
    private func walk(from: Double = 0, until: Double, east: Double = 0, by speed: Double = 1.25) -> [GPSFix] {
        stride(from: from, through: until, by: 2).map {
            fix($0, east + ($0 - from) * speed, 0, speed: speed.magnitude)
        }
    }

    private func taken(_ time: Double, near place: Coordinate? = nil, error: Double? = nil) -> PhotoFacts {
        PhotoFacts(takenAt: Self.start + time, place: place, error: error)
    }

    private func expect(
        _ spot: PhotoSpot?, _ east: Double, along: Double? = nil, within: Double = 8,
        _ location: SourceLocation = #_sourceLocation
    ) {
        guard let spot else { return #expect(Bool(false), "No place", sourceLocation: location) }
        #expect(spot.place.distance(to: at(east, 0)) <= within, "\(spot)", sourceLocation: location)
        #expect(abs(spot.along - (along ?? east)) <= within + 0.01 * east, "\(spot)", sourceLocation: location)
    }

    // MARK: By time

    @Test func theTimeSaysWhereOnTheWay() throws {
        let times = try times(walk(until: 1600))
        expect(times.spot(of: taken(0)), 0)
        expect(times.spot(of: taken(800)), 1000)
        expect(times.spot(of: taken(801.3)), 1001)
        expect(times.spot(of: taken(1600)), 2000)
        #expect(times.spot(of: taken(800))?.isOnce == true)
    }

    @Test func beforeAndAfterTheHikeThereIsNoPlace() throws {
        let times = try times(walk(until: 1600))
        // A moment before the first place and after the last, nobody is far from it.
        expect(times.spot(of: taken(-20)), 0)
        expect(times.spot(of: taken(1625)), 2000)
        for time in [-60.0, -86_400, 1700, 87_200] as [Double] { #expect(times.spot(of: taken(time)) == nil) }
        #expect(times.spot(of: PhotoFacts()) == nil)
        #expect(WalkedTimes(stays: []).spot(of: taken(0, near: at(0, 0))) == nil)
    }

    /// iOS sends no places to a phone that doesn't move, and that is when most photos are taken.
    @Test func whoStandsStillIsWhereTheyWere() throws {
        let times = try times(walk(until: 800) + walk(from: 1400, until: 2000, east: 1010))
        expect(times.spot(of: taken(1100)), 1000, within: 12)
        // So long that they can have been somewhere else and come back.
        let long = try self.times(walk(until: 800) + walk(from: 4400, until: 5000, east: 1010))
        #expect(long.spot(of: taken(2600)) == nil)
        expect(long.spot(of: taken(820)), 1000, within: 12)
    }

    @Test func whereGPSWasMissingOnTheWayThereIsNoPlace() throws {
        // 300 m further on after 4 minutes.
        let times = try times(walk(until: 800) + walk(from: 1040, until: 2000, east: 1300))
        #expect(times.spot(of: taken(920)) == nil)
        expect(times.spot(of: taken(815)), 1000, within: 12)
        expect(times.spot(of: taken(1030)), 1300, within: 12)
        // Its own place helps there, if that is on the line.
        expect(times.spot(of: taken(920, near: at(1310, 20))), 1310, within: 12)
        #expect(times.spot(of: taken(920, near: at(1150, 0))) == nil)
    }

    @Test func aBreakIsWhereItWasTaken() throws {
        // Two hours at the same place, without any place recorded.
        let fixes = walk(until: 800) + walk(from: 8000, until: 8800, east: 1005)
        let rest = try times(fixes, pauses: [(802, 7998)])
        expect(rest.spot(of: taken(4000)), 1000, within: 12)
        expect(rest.spot(of: taken(8400)), 1505, within: 15)
        // The hike went on a mile from there, and nobody knows how the hiker got to it.
        let far = try times(
            walk(until: 800) + walk(from: 2000, until: 2800, east: 2600), pauses: [(802, 1998)])
        #expect(far.spot(of: taken(1400)) == nil)
        expect(far.spot(of: taken(810)), 1000, within: 12)
        // Also when it was so short that GPS seems not to have been missing.
        let short = try times(walk(until: 800) + walk(from: 824, until: 1600, east: 1400), pauses: [(801, 823)])
        expect(short.spot(of: taken(808)), 1000, within: 12)
        expect(short.spot(of: taken(820)), 1400, along: 1000, within: 20)
    }

    @Test func aDriveHasNoPlaces() throws {
        // Driven off after 1000 m, with the hike still running, to somewhere 9 km away.
        let drive = stride(from: 802.0, through: 1400, by: 2).map { fix($0, 1000 + ($0 - 800) * 15, 0, speed: 15) }
        let home = try times(walk(until: 800) + drive, end: 1400)
        expect(home.spot(of: taken(400)), 500)
        #expect(home.spot(of: taken(1200)) == nil && home.spot(of: taken(1400)) == nil)
        #expect(home.spot(of: taken(1200, near: at(7000, 0))) == nil)
        // On from there on foot, far enough that it is part of the hike.
        let on = try times(walk(until: 800) + drive + walk(from: 1402, until: 2600, east: 10_000), end: 2600)
        expect(on.spot(of: taken(400)), 500)
        #expect(on.spot(of: taken(1100)) == nil)
        let later = try #require(on.spot(of: taken(2400)))
        #expect(later.place.distance(to: at(11_247, 0)) < 15 && later.along > 1900 && later.along < 2400, "\(later)")
    }

    // MARK: By its own place

    @Test func itsOwnPlaceOnlyCountsWithoutATimeThatFits() throws {
        let times = try times(walk(until: 1600))
        // Both fit, and the time is the better one.
        expect(times.spot(of: taken(800, near: at(1040, 20))), 1000)
        // A camera set to another day.
        expect(times.spot(of: taken(-400_000, near: at(700, 30))), 700)
        expect(times.spot(of: PhotoFacts(place: at(700, 30))), 700)
        // Not near the line, or nobody knows how near.
        #expect(times.spot(of: PhotoFacts(place: at(700, 80))) == nil)
        #expect(times.spot(of: PhotoFacts(place: at(700, 30), error: 400)) == nil)
    }

    /// Such as one that a friend took somewhere else at the same time, or a camera whose clock is off by half an hour.
    @Test func aPlaceFarAwaySaysThatTheTimeIsWrong() throws {
        let times = try times(walk(until: 1600))
        #expect(times.spot(of: taken(800, near: at(1000, 30_000))) == nil)
        expect(times.spot(of: taken(200, near: at(1800, 10))), 1800)
        // A location as rough as this says nothing either way.
        expect(times.spot(of: taken(200, near: at(1800, 10), error: 3000)), 250)
    }

    @Test func whereTheHikerCameByTwiceNobodyKnowsWhichTime() throws {
        let back = stride(from: 802.0, through: 1600, by: 2).map { fix($0, 1000 - ($0 - 800) * 1.25, 3, speed: 1.25) }
        let times = try times(walk(until: 800) + back)
        let twice = try #require(times.spot(of: PhotoFacts(place: at(400, 10))))
        #expect(!twice.isOnce && abs(twice.along - 400) < 15 && twice.place.distance(to: at(400, 0)) < 8, "\(twice)")
        // At the far end it is once, and the time always tells.
        #expect(times.spot(of: PhotoFacts(place: at(990, 10)))?.isOnce == true)
        let second = try #require(times.spot(of: taken(1280)))
        #expect(second.isOnce && abs(second.along - 1600) < 25, "\(second)")
    }

    // MARK: Groups and order

    @Test func photosThatWouldCoverEachOtherAreOneGroup() {
        func photo(_ east: Double?) -> HikePhoto {
            HikePhoto(takenAt: nil, spot: east.map { PhotoSpot(place: at($0, 0), along: $0) }, addedAt: 0)
        }
        let photos = [0, 30, 90, 110, 300, nil].map(photo)
        func groups(_ apart: Double) -> [[HikePhoto.ID]] { PhotoGroup.all(photos, apart: apart).map(\.photos) }
        #expect(groups(50).map(\.count) == [2, 2, 1])
        #expect(groups(1).map(\.count) == [1, 1, 1, 1, 1])
        #expect(groups(1000) == [photos.prefix(5).map(\.id)])
        // Never two closer together than that.
        for apart in [20.0, 60, 100, 250] {
            let all = PhotoGroup.all(photos, apart: apart)
            for (index, one) in all.enumerated() {
                #expect(all.dropFirst(index + 1).allSatisfy { $0.place.distance(to: one.place) > apart })
            }
        }
    }
}
