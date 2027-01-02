import Foundation
import Testing

@testable import TrailKit

/// Where a photo is shown to others: on a trail, and no more exact than that.
struct PhotoPlacesTests {
    private func trail(_ id: String, _ line: [Coordinate]) -> Hike {
        var hike = testHike([line])
        (hike.id, hike.name) = (id, "Trail \(id)")
        return hike
    }
    /// A mile and a half east, as walked `north` of the trail.
    private func walked(north: Double = 12, until end: Double = 2400) -> WalkedTimes {
        WalkedTimes(
            stays: stride(from: 0, through: end, by: 25).map {
                .init(from: $0, to: $0, place: at($0, north), along: $0)
            })
    }
    private func spot(_ east: Double, _ north: Double = 12) -> PhotoSpot {
        PhotoSpot(place: at(east, north), along: east)
    }

    private func hasFourDecimals(_ place: Coordinate) -> Bool {
        [place.latitude, place.longitude].allSatisfy { "\($0)".split(separator: ".").last?.count ?? 0 <= 4 }
    }

    @Test func isOnTheTrailAndNotWhereTheHikerStood() throws {
        let trails = TrailNetwork(hikes: [trail("a", [at(0, 0), at(3000, 0)])])
        let places = try #require(PhotoPlaces(around: spot(1200), walked: walked(), on: trails, of: "a"))
        let first = places.all[places.first]
        #expect(first.trail == "a" && first.name == "Trail a" && first.along == 1200)
        // On the line but for the rounding.
        #expect(first.at.distance(to: at(1200, 0)) < 8)
        #expect(places.all.allSatisfy { hasFourDecimals($0.at) && $0.trail == "a" })
        // Half a mile both ways, in order, and each another place.
        #expect(abs(places.all[0].along - 395) < 12 && abs((places.all.last?.along ?? 0) - 2000) < 12)
        #expect(places.all.map(\.along) == places.all.map(\.along).sorted())
        #expect(zip(places.all, places.all.dropFirst()).allSatisfy { $0.at != $1.at })
    }

    @Test func itCanOnlyBeMovedWhereTheHikerWas() throws {
        let trails = TrailNetwork(hikes: [trail("a", [at(-5000, 0), at(9000, 0)])])
        let places = try #require(PhotoPlaces(around: spot(100), walked: walked(until: 300), on: trails, of: "a"))
        #expect(places.all.allSatisfy { (0...300).contains($0.along) })
        // Nobody knows the way: then there is only the one place.
        let alone = try #require(PhotoPlaces(around: spot(100), walked: .init(stays: []), on: trails, of: "a"))
        #expect(alone.all.count == 1 && alone.first == 0)
    }

    @Test func farFromATrailThereIsNone() {
        let trails = TrailNetwork(hikes: [trail("a", [at(0, 0), at(3000, 0)])])
        func places(_ north: Double) -> PhotoPlaces? {
            PhotoPlaces(around: spot(1200, north), walked: walked(north: north), on: trails, of: "a")
        }
        #expect(places(45) != nil)
        #expect(places(55) == nil)
        #expect(places(2000) == nil)
    }

    /// At a fork GPS can't tell which of them it was, but the hike can.
    @Test func prefersTheTrailOfTheHike() throws {
        let trails = TrailNetwork(hikes: [
            trail("a", [at(0, 0), at(3000, 0)]), trail("b", [at(0, 18), at(3000, 18)]),
            trail("c", [at(0, 80), at(3000, 80)]),
        ])
        func name(of hike: String?, _ north: Double) -> String? {
            PhotoPlaces(around: spot(1200, north), walked: .init(stays: []), on: trails, of: hike)?.all[0].trail
        }
        #expect(name(of: "a", 12) == "a" && name(of: "b", 12) == "b" && name(of: nil, 12) == "b")
        // But not when it is clearly another.
        #expect(name(of: "a", 75) == "c")
    }

    @Test func whereItCrossesToAnotherTrailTheNameFollows() throws {
        let trails = TrailNetwork(hikes: [
            trail("a", [at(0, 0), at(1200, 0)]), trail("b", [at(1200, 0), at(3000, 0)]),
        ])
        let places = try #require(PhotoPlaces(around: spot(1000), walked: walked(), on: trails, of: "a"))
        #expect(places.all.first?.trail == "a" && places.all.last?.trail == "b")
    }

    @Test func theEditionSaysItForEachPhoto() async throws {
        let phone = try Phone(
            try .make {
                $0.hikes = ["east": ["a"]]
                $0.lines = ["a": [at(0, 0), at(3000, 0)]]
            })
        let edition = try await phone.library().open(isHiking: false)
        var photos = (0..<3).map { _ in HikePhoto(takenAt: nil, spot: nil, addedAt: 0) }
        (photos[0].spot, photos[1].spot) = (spot(1000), spot(1000, 500))
        let found = await edition.places(for: photos, on: walked(), of: "a")
        #expect(try found[photos[0].id]?.get().all.contains { $0.trail == "a" } == true)
        #expect(found[photos[1].id] == .failure(.farFromTrails))
        #expect(found[photos[2].id] == .failure(.notKnown))
    }

    @Test func onlyTheMonthGoes() throws {
        let detroit = try #require(TimeZone(identifier: "America/Detroit"))
        let now = Date(timeIntervalSince1970: 1_798_776_000)  // 2027-01-01, 4:00 in London
        // The last evening of the year, when it was the next one in London already.
        #expect(PhotoMonth.of(1_798_765_200 + 3600, in: detroit, now: now) == "2026-12")
        #expect(PhotoMonth.of(1_798_765_200 + 3600, in: .gmt, now: now) == "2027-01")
        // A camera with a wrong clock.
        #expect(PhotoMonth.of(1_802_000_000, in: detroit, now: now) == nil)
        #expect(PhotoMonth.of(1_400_000_000, in: detroit, now: now) == nil)
        #expect(PhotoMonth.of(0, in: detroit, now: now) == nil)
    }
}
