import Foundation
import Testing

@testable import TrailKit

struct PhotoFactsTests {
    private let detroit = TimeZone(identifier: "America/Detroit")!
    /// 9:41:12 in Detroit, in winter.
    private let winter = Date(timestamp: "2026-12-20T14:41:12Z")!.timeIntervalSince1970

    private func taken(
        _ time: String?, _ offset: String? = nil, gps: [String: Any] = [:], part: String? = nil, zone: TimeZone? = nil
    ) -> Double? {
        var exif: [String: Any] = [:]
        exif["DateTimeOriginal"] = time
        exif["OffsetTimeOriginal"] = offset
        exif["SubsecTimeOriginal"] = part
        return PhotoFacts(exif: exif, gps: gps, zone: zone ?? detroit).takenAt
    }

    @Test func theTimeZoneOfThePhotoCounts() {
        let tokyo = TimeZone(identifier: "Asia/Tokyo")!
        // Wherever the phone is by now.
        #expect(taken("2026:12:20 09:41:12", "-05:00", zone: tokyo) == winter)
        #expect(taken("2026:12:20 20:11:12", "+05:30") == winter)
        #expect(taken("2026:12:20 14:41:12", "Z") == winter)
        #expect(taken("2026:12:20 09:41:12", "-05:00", part: "250") == winter + 0.25)
    }

    @Test func withoutOneItIsThatOfThePhoneOnThatDay() {
        #expect(taken("2026:12:20 09:41:12") == winter)
        // Summer time, though it is winter now.
        #expect(
            taken("2026:07:20 09:41:12") == Date(timestamp: "2026-07-20T13:41:12Z")!.timeIntervalSince1970)
        for broken in ["", "   :  ", "-5", "+99:00"] { #expect(taken("2026:12:20 09:41:12", broken) == winter) }
    }

    @Test func theTimeOfTheSatellitesHelpsWithoutATimeZone() {
        let gps: [String: Any] = ["DateStamp": "2026:12:20", "TimeStamp": "14:41:12"]
        #expect(taken("2026:12:20 23:41:12", gps: gps) == winter)
        #expect(
            taken("2026:12:20 09:41:12", "-05:00", gps: ["DateStamp": "2026:12:20", "TimeStamp": "14:00:00"]) == winter)
    }

    /// Some cameras and apps write only that one.
    @Test func theTimeOfTheSatellitesIsEnough() {
        let gps: [String: Any] = ["DateStamp": "2026:12:20", "TimeStamp": "14:41:12"]
        #expect(taken(nil, gps: gps) == winter)
        #expect(taken("0000:00:00 00:00:00", "-05:00", gps: gps) == winter)
        #expect(
            taken(nil, gps: ["TimeStamp": "14:41:12"]) == nil && taken(nil, gps: ["DateStamp": "2026:12:20"]) == nil)
        #expect(taken(nil, gps: ["DateStamp": "2026:13:40", "TimeStamp": "14:41:12"]) == nil)
    }

    @Test func whatIsNoTimeIsNone() {
        for text in [nil, "", "0000:00:00 00:00:00", "    :  :     :  :  ", "2026:13:40 09:41:12", "2026-12-20"] {
            #expect(taken(text, "-05:00") == nil)
        }
    }

    @Test func readsThePlace() {
        func facts(_ gps: [String: Any]) -> PhotoFacts { PhotoFacts(exif: [:], gps: gps, zone: detroit) }
        let here: [String: Any] = ["Latitude": 45.1, "LatitudeRef": "N", "Longitude": 83.5, "LongitudeRef": "W"]
        #expect(facts(here).place == Coordinate(latitude: 45.1, longitude: -83.5))
        #expect(facts(here.merging(["HPositioningError": 12.5]) { $1 }).error == 12.5)
        #expect(facts(here.merging(["Status": "V"]) { $1 }).place == nil)
        #expect(facts(["Latitude": 0.0, "Longitude": 0.0]).place == nil)
        #expect(facts(["Latitude": 45.1]).place == nil && facts([:]) == PhotoFacts())
    }
}
