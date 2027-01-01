import Foundation

/// What a photo says of itself: when it was taken, and where.
public struct PhotoFacts: Sendable, Equatable {
    /// Unix seconds. Nil when it doesn't say.
    public var takenAt: Double?
    public var place: Coordinate?
    /// How far that can be out, m. Nil when it doesn't say.
    public var error: Double?

    public init(takenAt: Double? = nil, place: Coordinate? = nil, error: Double? = nil) {
        (self.takenAt, self.place, self.error) = (takenAt, place, error)
    }

    /// - Parameters:
    ///   - exif, gps: As ImageIO reads them.
    ///   - zone: For a photo that doesn't say in which time zone its time is.
    public init(exif: [String: Any], gps: [String: Any], zone: TimeZone) {
        place = Self.place(gps)
        error = place == nil ? nil : (gps["HPositioningError"] as? NSNumber)?.doubleValue
        guard let local = Self.seconds(exif["DateTimeOriginal"] as? String) else {
            takenAt = Self.time(gps)
            return
        }
        let part = (exif["SubsecTimeOriginal"] as? String).flatMap { Double("0.\($0)") } ?? 0
        if let offset = Self.offset(exif["OffsetTimeOriginal"] as? String) {
            takenAt = local - offset + part
        } else if let satellites = Self.time(gps) {
            // That of the satellites is the same everywhere.
            takenAt = satellites
        } else {
            takenAt = Self.time(local, in: zone) + part
        }
    }

    /// "2026:12:20 09:41:12", as if it were in Greenwich. Nil for what is no time, such as the zeros of a camera that was never set.
    static func seconds(_ text: String?) -> Double? {
        guard let match = text?.wholeMatch(of: /(\d{4}):(\d\d):(\d\d) (\d\d):(\d\d):(\d\d)\s*/) else { return nil }
        let numbers = [match.1, match.2, match.3, match.4, match.5, match.6].compactMap { Int($0) }
        guard numbers.count == 6, numbers[0] >= 1900 else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        let parts = DateComponents(
            year: numbers[0], month: numbers[1], day: numbers[2], hour: numbers[3], minute: numbers[4],
            second: numbers[5])
        guard parts.isValidDate(in: calendar) else { return nil }
        return calendar.date(from: parts)?.timeIntervalSince1970
    }

    /// "-05:00" in seconds.
    static func offset(_ text: String?) -> Double? {
        guard let text else { return nil }
        if text.trimmingCharacters(in: .whitespaces) == "Z" { return 0 }
        guard let match = text.wholeMatch(of: /([+-])(\d\d):(\d\d)\s*/), let hours = Double(match.2),
            let minutes = Double(match.3), hours <= 14, minutes < 60
        else { return nil }
        return (match.1 == "-" ? -1 : 1) * (hours * 3600 + minutes * 60)
    }

    /// The time on the clocks of `zone`, with its summer time as it was on that day.
    private static func time(_ local: Double, in zone: TimeZone) -> Double {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        let units: Set<Calendar.Component> = [.year, .month, .day, .hour, .minute, .second]
        let parts = calendar.dateComponents(units, from: Date(timeIntervalSince1970: local))
        calendar.timeZone = zone
        return calendar.date(from: parts)?.timeIntervalSince1970 ?? local
    }

    private static func time(_ gps: [String: Any]) -> Double? {
        guard let day = gps["DateStamp"] as? String, let time = gps["TimeStamp"] as? String else { return nil }
        return seconds("\(day) \(time.prefix(8))")
    }

    private static func place(_ gps: [String: Any]) -> Coordinate? {
        guard let latitude = (gps["Latitude"] as? NSNumber)?.doubleValue,
            let longitude = (gps["Longitude"] as? NSNumber)?.doubleValue,
            // A receiver that knew no place.
            gps["Status"] as? String != "V", latitude != 0 || longitude != 0, latitude.magnitude <= 90,
            longitude.magnitude <= 180
        else { return nil }
        return Coordinate(
            latitude: gps["LatitudeRef"] as? String == "S" ? -latitude.magnitude : latitude,
            longitude: gps["LongitudeRef"] as? String == "W" ? -longitude.magnitude : longitude)
    }
}
