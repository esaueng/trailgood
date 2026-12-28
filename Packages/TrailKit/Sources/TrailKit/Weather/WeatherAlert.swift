import Foundation

/// An alert of the National Weather Service, in its own words. Never shorten them so that they say something else.
public struct WeatherAlert: Sendable, Hashable, Identifiable {
    /// How bad it can get. One this app doesn't know counts as `unknown`, not as harmless.
    public enum Severity: String, Sendable, CaseIterable {
        case extreme = "Extreme", severe = "Severe", moderate = "Moderate", minor = "Minor", unknown = "Unknown"
    }

    public let id: String
    /// "Winter Storm Warning".
    public let event: String
    public let severity: Severity
    /// "Observed", "Likely", "Possible", "Unlikely" or "Unknown".
    public let certainty: String
    /// "Immediate", "Expected", "Future", "Past" or "Unknown".
    public let urgency: String
    public let sent: Date
    public let from: Date
    /// Nil when no end is given. Then a newer text was due at `expires`, and nobody knows more.
    public let to: Date?
    public let expires: Date
    /// "Winter Storm Warning issued December 24 at 2:17PM EST until December 25 at 10:00AM EST by NWS Grand Rapids MI".
    public let headline: String?
    /// "WINTER STORM WARNING REMAINS IN EFFECT UNTIL 10 AM EST FRIDAY".
    public let short: String?
    public let text: String
    /// What to do.
    public let advice: String?
    /// The places in words, such as "Mason; Lake; Oceana".
    public let area: String
    /// "NWS Grand Rapids MI".
    public let source: String
    /// Every place it is for is on the map. When not, it counts everywhere: nobody may miss one because of that.
    public let isPlaced: Bool
    /// The outlines, a little larger than the real ones, for the map and for `covers`.
    public let outlines: [[Coordinate]]

    /// The last moment that is known to be in it.
    public var lastKnown: Date { to ?? expires }

    /// Whether it is for a place, or may be.
    public func covers(_ place: Coordinate) -> Bool {
        !isPlaced || outlines.contains { Self.is(place, inside: $0) }
    }

    /// Whether it holds at any moment of a time.
    public func holds(during time: DateInterval) -> Bool { from <= time.end && lastKnown > time.start }

    private static func `is`(_ place: Coordinate, inside outline: [Coordinate]) -> Bool {
        guard var last = outline.last else { return false }
        var isInside = false
        for next in outline {
            if (next.latitude > place.latitude) != (last.latitude > place.latitude) {
                let share = (place.latitude - next.latitude) / (last.latitude - next.latitude)
                if place.longitude < next.longitude + share * (last.longitude - next.longitude) { isInside.toggle() }
            }
            last = next
        }
        return isInside
    }
}

/// The alerts for Michigan as they were when they were read.
///
/// They come with everything else, about once an hour at best, so this is no warning system: a storm can be over before its
/// warning is on the phone. No alert means only that there was none at `read`.
public struct WeatherAlerts: Sendable, Hashable {
    public let read: Date
    /// By when they begin.
    public let all: [WeatherAlert]

    /// Older than this a new alert may well be missing, s.
    public static let limit = 2 * 3600.0

    /// The worst first.
    public func at(_ place: Coordinate, during time: DateInterval) -> [WeatherAlert] {
        during(time).filter { $0.covers(place) }
    }

    /// Those for any place, the worst first.
    public func during(_ time: DateInterval) -> [WeatherAlert] {
        let order = WeatherAlert.Severity.allCases
        func rank(_ alert: WeatherAlert) -> Int { order.firstIndex(of: alert.severity) ?? 0 }
        return all.filter { $0.holds(during: time) }
            .sorted { (rank($0), $0.from, $0.id) < (rank($1), $1.from, $1.id) }
    }

    public func age(at now: Date) -> WeatherAge { WeatherAge(made: read, limit: Self.limit, now: now) }
}

/// `alerts-*.json`.
struct AlertList: Decodable {
    struct Entry: Decodable {
        var id, event, severity, certainty, urgency: String
        var sent, from: Int
        var to: Int?
        var expires: Int
        var headline, short: String?
        var text: String
        var advice: String?
        var area, source: String
        var outline: [String]?
        var zones: [String]
        var placed: Bool
    }
    var format: Int
    var read: Int
    var alerts: [Entry]
    var zones: [String: [String]]

    var value: WeatherAlerts {
        func date(_ seconds: Int) -> Date { Date(timeIntervalSince1970: Double(seconds)) }
        return WeatherAlerts(
            read: date(read),
            all: alerts.map { alert in
                let texts = (alert.outline ?? []) + alert.zones.flatMap { zones[$0] ?? [] }
                let outlines = texts.compactMap(OutlineLine.line).filter { $0.count >= 3 }
                let isPlaced =
                    alert.placed && !outlines.isEmpty && outlines.count == texts.count
                    && alert.zones.allSatisfy { zones[$0] != nil }
                return WeatherAlert(
                    id: alert.id, event: alert.event, severity: .init(rawValue: alert.severity) ?? .unknown,
                    certainty: alert.certainty, urgency: alert.urgency, sent: date(alert.sent), from: date(alert.from),
                    to: alert.to.map(date), expires: date(alert.expires), headline: alert.headline, short: alert.short,
                    text: alert.text, advice: alert.advice, area: alert.area, source: alert.source, isPlaced: isPlaced,
                    outlines: outlines)
            })
    }
}
