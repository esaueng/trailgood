import Foundation
import Synchronization

/// How the hiker wants to read numbers. Everything is kept in meters, seconds and °C, and only said this way.
struct UnitChoice: Hashable, Sendable {
    enum Length: String, Codable, CaseIterable {
        /// And feet.
        case miles
        /// And meters.
        case kilometers
    }

    enum Pace: String, Codable, CaseIterable {
        /// Minutes for each mile or kilometer.
        case minutes
        /// Miles or kilometers an hour.
        case speed
    }

    enum Temperature: String, Codable, CaseIterable { case fahrenheit, celsius }

    var length: Length
    var pace = Pace.minutes
    var temperature: Temperature

    /// In one line of Settings, such as "Miles, °F".
    var summary: String {
        "\(length == .miles ? "Miles" : "Kilometers"), \(temperature == .fahrenheit ? "°F" : "°C")"
    }
}

extension UnitChoice {
    /// As Language & Region has them on this device. It has nothing for a pace.
    ///
    /// Every number on the screen asks for this, and the system needs long to say it. So it is only asked again when something
    /// has changed there.
    static var ofThisDevice: UnitChoice {
        let locale = Locale.current
        return known.withLock {
            if let known = $0, known.locale == locale { return known.units }
            let units = UnitChoice(of: locale)
            $0 = (locale, units)
            return units
        }
    }

    private static let known = Mutex<(locale: Locale, units: UnitChoice)?>(nil)

    init(of locale: Locale) {
        #if DEBUG
            Self.timesAsked.add(1, ordering: .relaxed)
        #endif
        length = locale.measurementSystem == .metric ? .kilometers : .miles
        temperature = UnitTemperature(forLocale: locale) == .celsius ? .celsius : .fahrenheit
    }

    #if DEBUG
        /// How often the system had to say it, for the test that counts it.
        static let timesAsked = Atomic(0)
    #endif
}

/// It also comes from another version of the app, on the other device. What this one doesn't know is as the device has it.
extension UnitChoice: Codable {
    private enum CodingKeys: CodingKey { case length, pace, temperature }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self = .ofThisDevice
        if let length = try? values.decode(Length.self, forKey: .length) { self.length = length }
        if let pace = try? values.decode(Pace.self, forKey: .pace) { self.pace = pace }
        if let heat = try? values.decode(Temperature.self, forKey: .temperature) { temperature = heat }
    }
}

extension Units {
    /// What the hiker has chosen, for Settings to change. The watch gets it from the iPhone.
    static let choice = Setting<UnitChoice>("units") { .ofThisDevice }

    #if DEBUG
        /// Other units for one test, while others run beside it.
        @TaskLocal static var inTest: UnitChoice?
        static var chosen: UnitChoice { inTest ?? choice.value }
    #else
        static var chosen: UnitChoice { choice.value }
    #endif

    // MARK: Pace

    /// How fast somebody walks, as they like to read it: "25:45" for minutes and seconds, to a quarter of a minute as it is
    /// never surer than that, or "2.3" an hour. What it is for goes next to it: see `paceName`.
    ///
    /// - Parameters:
    ///   - pace: s for each metre.
    ///   - exactly: To the second, for what is over, such as a mile of a saved hike.
    static func pace(_ pace: Double, exactly: Bool = false) -> String {
        guard chosen.pace == .minutes else { return speedNumber(pace) }
        let seconds = seconds(pace, exactly: exactly)
        return "\(seconds / 60):\(String(format: "%02d", seconds % 60))"
    }

    /// What `pace` is for: "a mile", "a km", "mph" or "km/h".
    static var paceName: String {
        chosen.pace == .minutes ? (isMetric ? "a km" : "a mile") : speedName
    }

    /// The same right after the number, where there is little room: "/mi", "/km", "mph" or "km/h".
    static var paceUnit: String { chosen.pace == .minutes ? (isMetric ? "/km" : "/mi") : speedName }

    /// For VoiceOver: "25 minutes 45 seconds a mile", or "2.3 miles an hour".
    static func paceSpoken(_ pace: Double, exactly: Bool = false) -> String {
        guard chosen.pace == .minutes else { return spoken(speed(pace)) }
        let seconds = seconds(pace, exactly: exactly)
        let parts = [(seconds / 60, "minute"), (seconds % 60, "second")].filter { $0.0 > 0 }
        return parts.map { "\($0.0) \($0.1)\($0.0 == 1 ? "" : "s")" }.joined(separator: " ")
            + (isMetric ? " a kilometer" : " a mile")
    }

    /// How fast the hiker usually is, always as a speed: "2.5 mph".
    static func speed(_ pace: Double) -> String { "\(speedNumber(pace))\u{00A0}\(speedName)" }

    /// The same as minutes, for the line under it: "24 minutes a mile".
    static func minutes(_ pace: Double) -> String {
        "\(Int((pace * longUnit / 60).rounded())) minutes \(isMetric ? "a kilometer" : "a mile")"
    }

    private static var speedName: String { isMetric ? "km/h" : "mph" }

    private static func speedNumber(_ pace: Double) -> String {
        (3600 / pace / longUnit).formatted(.number.precision(.fractionLength(1)))
    }

    private static func seconds(_ pace: Double, exactly: Bool) -> Int {
        let step = exactly ? 1.0 : 15
        return Int((pace * longUnit / step).rounded() * step)
    }

    // MARK: Heat

    /// "41°", from °C. The unit isn't said: whoever reads it has chosen it.
    static func temperature(_ celsius: Double) -> String {
        "\(Int((chosen.temperature == .celsius ? celsius : celsius * 9 / 5 + 32).rounded()))°"
    }

    // MARK: The scale of the map

    /// The lengths that the scale of the map can have, m, and what it calls them, the shortest first.
    static var scales: [(metres: Double, name: String)] {
        if isMetric {
            return [50.0, 100, 200, 500].map { ($0, "\(Int($0))\u{00A0}m") }
                + [1.0, 2, 5, 10, 20, 50, 100].map { ($0 * 1000, "\(Int($0))\u{00A0}km") }
        }
        return [100.0, 200, 500].map { ($0 * 0.3048, "\(Int($0))\u{00A0}ft") }
            + [(0.25, "¼"), (0.5, "½"), (1, "1")].map { ($0.0 * mile, "\($0.1)\u{00A0}mile") }
            + [2.0, 5, 10, 25, 50].map { ($0 * mile, "\(Int($0))\u{00A0}miles") }
    }

    // MARK: Read out

    /// A text with numbers from here as VoiceOver should say it: "1.3 mi" as "1.3 miles", "2½ h" as "2½ hours" and "41°" as
    /// "41 degrees". The space that keeps a number and its unit on one line tells what is a unit, so words stay as they are.
    static func spoken(_ text: String) -> String {
        text.replacing(withUnit) { match in
            let (number, unit) = (String(match.output.1), String(match.output.2))
            guard let (one, more) = names[unit] else { return "\(number) \(unit)" }
            return "\(number) \(["1", "¼", "½", "¾"].contains(number) ? one : more)"
        }
        .replacing(degrees) { match in
            "\(match.output.1.isEmpty ? "" : "minus ")\(match.output.2) \(match.output.2 == "1" ? "degree" : "degrees")"
        }
    }

    // Making them takes five times as long as using them, and during a hike that is several times a second. Nothing changes them, so
    // any thread can use them.
    private nonisolated(unsafe) static let withUnit = /([\d.,]*[\d¼½¾])\u{00A0}(km\/h|mph|min|mi|km|ft|m|h|MB|GB)\b/
    private nonisolated(unsafe) static let degrees = /(-?)(\d+)°/

    private static let names = [
        "mi": ("mile", "miles"), "km": ("kilometer", "kilometers"), "ft": ("foot", "feet"), "m": ("meter", "meters"),
        "h": ("hour", "hours"), "min": ("minute", "minutes"), "mph": ("mile an hour", "miles an hour"),
        "km/h": ("kilometer an hour", "kilometers an hour"), "MB": ("megabyte", "megabytes"),
        "GB": ("gigabyte", "gigabytes"),
    ]
}
