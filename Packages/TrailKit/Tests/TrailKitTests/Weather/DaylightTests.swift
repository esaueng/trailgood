import Foundation
import Testing
import WaterKit

@testable import TrailKit

struct DaylightTests {
    /// From the almanac of the U.S. Naval Observatory: first light, sunrise, sunset and last light by the clock there.
    @Test(arguments: [
        ("2026-06-21", 42.33, -83.05, "America/Detroit", ["05:21", "05:56", "21:12", "21:47"]),
        ("2026-12-21", 42.33, -83.05, "America/Detroit", ["07:26", "07:58", "17:03", "17:35"]),
        // The day the clocks go back, and one on which they go forward.
        ("2026-11-01", 42.33, -83.05, "America/Detroit", ["06:36", "07:06", "17:25", "17:55"]),
        ("2027-03-14", 45.11, -87.61, "America/Menominee", ["06:36", "07:05", "18:55", "19:24"]),
        // The west of the Upper Peninsula is an hour behind.
        ("2026-06-21", 46.45, -90.17, "America/Menominee", ["04:29", "05:08", "20:57", "21:36"]),
        ("2026-12-27", 46.45, -90.17, "America/Menominee", ["07:09", "07:44", "16:20", "16:55"]),
        ("2026-09-22", 47.47, -87.89, "America/Detroit", ["07:08", "07:39", "19:49", "20:20"]),
        ("2027-01-03", 47.47, -87.89, "America/Detroit", ["08:04", "08:39", "17:13", "17:49"]),
        ("2027-07-04", 48.0, -88.9, "America/Detroit", ["05:21", "06:02", "21:58", "22:38"]),
        ("2028-02-29", 45.78, -84.73, "America/Detroit", ["06:48", "07:18", "18:25", "18:55"]),
    ])
    func itIsAsInTheAlmanac(day: String, latitude: Double, longitude: Double, zone: String, times: [String]) throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: zone))
        let parts = day.split(separator: "-").compactMap { Int($0) }
        let place = Coordinate(latitude: latitude, longitude: longitude)
        // At any time of the day the answer is that for the day.
        for hour in [0, 12, 23] {
            let date = try #require(
                calendar.date(
                    from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: hour, minute: 30)))
            let light = try #require(Daylight(on: date, at: place, calendar: calendar))
            for (found, time) in zip([light.firstLight, light.sunrise, light.sunset, light.lastLight], times) {
                let clock = time.split(separator: ":").compactMap { Int($0) }
                let expected = try #require(
                    calendar.date(
                        from: DateComponents(
                            year: parts[0], month: parts[1], day: parts[2], hour: clock[0], minute: clock[1])))
                // The almanac is rounded to the minute.
                #expect(
                    abs(found.timeIntervalSince(expected)) < 60,
                    "\(day) \(time): \(found.timeIntervalSince(expected)) s")
            }
        }
    }

    /// A phone from elsewhere shows the same moments, for the day that it has.
    @Test func itIsTheSameMomentOnEveryClock() throws {
        let place = Coordinate(latitude: 46.45, longitude: -90.17)
        let noon = try #require(Date(timestamp: "2026-12-27T18:00:00Z"))
        var lights: Set<Daylight> = []
        for zone in ["America/Menominee", "America/Detroit", "America/Los_Angeles"] {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = try #require(TimeZone(identifier: zone))
            lights.insert(try #require(Daylight(on: noon, at: place, calendar: calendar)))
        }
        #expect(lights.map(\.sunrise).allSatisfy { abs($0.timeIntervalSince(lights.first!.sunrise)) < 1 })
    }

    @Test func whereTheSunDoesNotSetThereIsNone() throws {
        let summer = try #require(Date(timestamp: "2026-06-21T12:00:00Z"))
        #expect(Daylight(on: summer, at: Coordinate(latitude: 70, longitude: 20)) == nil)
    }
}
