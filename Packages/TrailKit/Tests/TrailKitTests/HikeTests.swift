import Foundation
import Testing
import WaterKit

@testable import TrailKit

struct HikeTests {
    @Test func notesStayWithWhoWroteThem() {
        let notes = [
            "No E-bikes. Closed due to the bridge.", "Closed due to the bridge.",
            "National Park Service: The drive is closed.",
            "National Park Service: The drive is closed.",
            "U.S. Fish and Wildlife Service: Closed when there is hunting.",
        ]
        let access = Hike.Access(status: .unknown, closedMiles: 0, notes: notes, season: [])
        #expect(access.notes(of: .dnr) == ["No E-bikes. Closed due to the bridge."])
        #expect(access.notes(of: .parks) == ["The drive is closed."])
        #expect(access.notes(of: .wildlife) == ["Closed when there is hunting."])
        #expect(access.readFrom.isEmpty)
    }

    /// The data gives the time in UTC, where it can already be the next day.
    @Test(arguments: [
        ("2026-12-27T01:19:13+00:00", "2026-12-26"), ("2026-12-27T09:20:00+00:00", "2026-12-27"),
        ("2026-07-02T03:59:59+00:00", "2026-07-01"), ("2026-07-02T04:00:00+00:00", "2026-07-02"),
    ]) func closuresWereReadOnTheDayItWasInMichigan(read: String, day: String) throws {
        let json = """
            {"built": "2026-12-26", "features": [{
            "geometry": {"type": "MultiLineString", "coordinates": [[[-83, 45], [-83, 46]]]},
            "properties": {"id": "a", "name": "A", "place": "B", "shape": "loop", "trail_miles": 1, "parking": [],
            "access": {"status": "closed", "closed_miles": 1, "notes": [], "as_of": "\(read)",
            "reasons": ["Timber Harvest"]}, "sources": [],
            "confidence": "checked", "issues": []}}]}
            """
        let collection = try JSONDecoder().decode(HikeCollection.self, from: Data(json.utf8))
        #expect(collection.features[0].hike.access.reasons == ["Timber Harvest"])
        let asOf = try #require(collection.features[0].hike.access.asOf)
        let michigan = try #require(TimeZone(identifier: "America/Detroit"))
        #expect(asOf.formatted(Date.ISO8601FormatStyle(timeZone: michigan).year().month().day()) == day)
    }

    @Test(arguments: [
        (Hike.Access.Status.partlyClosed, true, true), (.partlyClosed, false, false), (.rerouted, true, true),
        (.rerouted, false, false), (.closed, true, false), (.closed, false, false), (.noClosureListed, false, true),
        (.unknown, false, true),
    ]) func leadsNobodyWhereTheStartMayBeClosed(status: Hike.Access.Status, isPlaced: Bool, leads: Bool) {
        var hike = testHike()
        hike.access.status = status
        hike.access.isPlaced = isPlaced
        hike.sections = [Hike.Section(kind: .closed, lines: [[at(100, 0), at(200, 0)]])]
        #expect(hike.givesDirections == leads)
    }

    /// Metres from the trail, how far out the place can be, and whether that is too far to start.
    @Test(arguments: [
        (0.0, 5.0, false), (1500, 30, false), (1700, 30, true), (45_000, 3000, true),
        // A better place may still come.
        (3000, 4000, nil), (1600, 30, nil), (0, 5000, nil),
    ] as [(Double, Double, Bool?)]) func isTooFarOnlyWhenThePlaceSaysSo(away: Double, accuracy: Double, isFar: Bool?) {
        #expect(testHike().isTooFar(from: at(-away, 0), accuracy: accuracy) == isFar)
    }

    /// Seconds since the start, metres from the trail, and how far out the place can be.
    @Test(arguments: [
        // One from before the start and one too rough to tell don't end the check.
        ([(-60, 0, 5), (1, 45_000, 60_000), (2, 45_000, 3000), (3, 45_000, 5)], [nil, nil, 45_000, nil]),
        // Once there, driving off later is not a start from too far away.
        ([(1, 0, 5), (2, 45_000, 5)], [nil, nil]),
    ] as [([(Double, Double, Double)], [Double?])])
    func asksOnceWhenAHikeStartedTooFarAway(fixes: [(Double, Double, Double)], expected: [Double?]) {
        var check = TooFarCheck(hike: testHike(), startedAt: 1000, wasThere: false)
        for (fix, expected) in zip(fixes, expected) {
            let place = at(-fix.1, 0)
            let away = check.distanceIfTooFar(
                GPSFix(
                    t: 1000 + fix.0, latitude: place.latitude, longitude: place.longitude, horizontalAccuracy: fix.2))
            #expect((away == nil) == (expected == nil))
            #expect(abs((away ?? 0) - (expected ?? 0)) < 100)
        }
    }

    @Test func aHikeStartedCloseEnoughCanLeadFurtherAway() {
        var check = TooFarCheck(hike: testHike(), startedAt: 1000, wasThere: true)
        let place = at(-2500, 0)
        let fix = GPSFix(t: 1600, latitude: place.latitude, longitude: place.longitude, horizontalAccuracy: 5)
        #expect(check.distanceIfTooFar(fix) == nil)
    }
}
