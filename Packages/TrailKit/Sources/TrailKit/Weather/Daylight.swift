import Foundation

/// When it gets light and dark at a place on a day. Worked out on the phone from the place and the date alone.
///
/// The times are for a flat horizon, as in every almanac. Behind a hill or in a forest it is dark sooner. They come from the
/// equations of NOAA's solar calculator and are right to about a minute.
public struct Daylight: Sendable, Hashable {
    /// The sun is 6° below the horizon: from here on one can see the ground without a lamp.
    public let firstLight: Date
    public let sunrise: Date
    public let sunset: Date
    /// The end of civil twilight: from here on one needs a lamp.
    public let lastLight: Date

    /// - Parameters:
    ///   - date: Any moment of the day.
    ///   - calendar: Whose day it is. Michigan has two time zones, and what counts is the phone's own clock.
    /// - Returns: Nil when the sun doesn't rise and set there on that day, which never happens in Michigan.
    public init?(on date: Date, at place: Coordinate, calendar: Calendar = .current) {
        guard let day = calendar.dateInterval(of: .day, for: date) else { return nil }
        let middle = day.start.addingTimeInterval(day.duration / 2)
        // The sun is highest at about this time, and it changes by less than a minute from day to day.
        var noon = middle
        for _ in 0..<2 {
            let turn = Self.sun(at: noon).equation / 60 + place.longitude / 15
            let hour = noon.timeIntervalSince1970 / 3600
            let solar = (hour + turn).truncatingRemainder(dividingBy: 24)
            let off = (12 - solar + 36).truncatingRemainder(dividingBy: 24) - 12
            noon = noon.addingTimeInterval(off * 3600)
        }
        func time(_ zenith: Double, _ side: Double) -> Date? {
            var time = noon
            // Where the sun is changes a little until then, so it is worked out again for the time that was found.
            for _ in 0..<3 {
                let sun = Self.sun(at: time)
                let (latitude, declination) = (place.latitude * .pi / 180, sun.declination)
                let cosine =
                    (cos(zenith * .pi / 180) - sin(latitude) * sin(declination)) / (cos(latitude) * cos(declination))
                guard abs(cosine) <= 1 else { return nil }
                let atNoon = Self.sun(at: noon).equation
                time = noon.addingTimeInterval(
                    side * acos(cosine) * 180 / .pi * 240 - (sun.equation - atNoon) * 60)
            }
            return time
        }
        // The upper edge of the sun, seen through the air, which lifts it: 34' and 16'.
        guard let sunrise = time(90.833, -1), let sunset = time(90.833, 1), let firstLight = time(96, -1),
            let lastLight = time(96, 1)
        else { return nil }
        (self.firstLight, self.sunrise, self.sunset, self.lastLight) = (firstLight, sunrise, sunset, lastLight)
    }

    /// How far the sun is north of the equator, rad, and how far a sundial is ahead of the clock, min.
    private static func sun(at time: Date) -> (declination: Double, equation: Double) {
        let radians = Double.pi / 180
        let century = (time.timeIntervalSince1970 / 86_400 + 2_440_587.5 - 2_451_545) / 36_525
        let mean = (280.46646 + century * (36_000.76983 + century * 0.0003032)) * radians
        let anomaly = (357.52911 + century * (35_999.05029 - 0.0001537 * century)) * radians
        let eccentricity = 0.016708634 - century * (0.000042037 + 0.0000001267 * century)
        let center =
            sin(anomaly) * (1.914602 - century * (0.004817 + 0.000014 * century))
            + sin(2 * anomaly) * (0.019993 - 0.000101 * century) + sin(3 * anomaly) * 0.000289
        let node = (125.04 - 1934.136 * century) * radians
        let longitude = mean + (center - 0.00569 - 0.00478 * sin(node)) * radians
        let tilt =
            (23 + (26 + (21.448 - century * (46.815 + century * (0.00059 - century * 0.001813))) / 60) / 60
                + 0.00256 * cos(node)) * radians
        let y = pow(tan(tilt / 2), 2)
        let equation =
            y * sin(2 * mean) - 2 * eccentricity * sin(anomaly) + 4 * eccentricity * y * sin(anomaly) * cos(2 * mean)
            - 0.5 * y * y * sin(4 * mean) - 1.25 * eccentricity * eccentricity * sin(2 * anomaly)
        return (asin(sin(tilt) * sin(longitude)), equation / radians * 4)
    }
}
