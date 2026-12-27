import Foundation
import Testing

@testable import TrailKit

struct HikeTests {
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
}
