import Foundation
import TrailKit
import WaterKit

/// What the app says about the weather at a place, for a hike or for the next hours. The texts are made when they are read, so
/// they are in the units the hiker has chosen now.
struct WeatherReport: Sendable, Hashable {
    /// Of the hike, or of the next hours.
    let time: DateInterval
    let isForHike: Bool
    let now: Date
    let place: Coordinate
    /// There is weather on this iPhone, though maybe not for this place or time.
    let hasWeather: Bool
    /// For `time` and the hours around it. Nil when there is none for this place or time.
    let forecast: Forecast?
    /// For `time` alone.
    let outlook: Outlook?
    /// The official alerts that hold at any moment of `time`, the worst first. Nil when nobody has looked for alerts: never say
    /// then that there are none, nor when the list is empty.
    let alerts: [WeatherAlert]?
    let alertsAge: WeatherAge?

    /// So long are the next hours, s.
    static let ahead = 12 * 3600.0
    /// From this chance on something is worth a word.
    static let possible = 0.2

    init(_ weather: Weather?, at place: Coordinate, from start: Date, hike: TimeInterval?, now: Date) {
        time = DateInterval(start: start, duration: max(hike ?? Self.ahead, 0))
        (isForHike, self.now, self.place, hasWeather) = (hike != nil, now, place, weather != nil)
        let end = max(time.end, start.addingTimeInterval(Self.ahead))
        // One that can't be read is none.
        forecast = try? weather?.forecast(at: place, from: min(start, now), to: end)
        outlook = forecast?.outlook(for: time)
        alerts = weather?.alerts(at: place, during: time)
        alertsAge = weather?.alerts?.age(at: now)
    }

    // MARK: In one line

    /// "41°, rain from about 3 PM, while you’re out". Nil without a forecast: see `nothing`.
    var line: String? {
        guard let outlook, let first = outlook.hours.first else { return nil }
        let (words, isLater) = Self.words(outlook)
        return "\(Units.temperature(first.temperature)), \(words)\(isForHike && isLater ? ", while you’re out" : "")"
    }

    /// Why there is no line.
    var nothing: String? {
        if line != nil { return nil }
        return hasWeather
            ? "There’s no forecast for this place and time on this iPhone."
            : "No weather on this iPhone yet. TrailGood gets it when you open it with a connection."
    }

    /// The sign next to the line, from SF Symbols.
    var symbol: String? {
        guard let hours = outlook?.hours, let first = hours.first else { return nil }
        // What matters most: a storm in an hour more than the sun of now.
        let order: [Forecast.Condition] = [.thunder, .ice, .snow, .mix, .rain]
        let hour = order.lazy.compactMap { condition in hours.first { $0.condition == condition } }.first ?? first
        return hour.condition.symbol(isNight: Self.isNight(hour.during.start, at: place))
    }

    /// The forecast ends before the hike does.
    var limit: String? {
        guard isForHike, let outlook, !outlook.isWhole else { return nil }
        return "The forecast only goes to \(Units.hour(outlook.during.end, seenAt: now)), and you may be out longer."
    }

    /// Rain and the like in words, and whether it begins only after the start. Never says that it stays dry: without any of it
    /// the words are about the sky.
    private static func words(_ outlook: Outlook) -> (String, isLater: Bool) {
        let start = outlook.during.start
        func isLater(_ time: DateInterval) -> Bool { time.start > start }
        /// One hour can be named. Of six nobody knows which.
        func isLong(_ time: DateInterval) -> Bool { time.duration > 5400 }
        func between(_ time: DateInterval) -> String {
            isLater(time) ? " between \(Units.hour(time.start)) and \(Units.hour(time.end))" : ""
        }
        func around(_ time: DateInterval) -> String {
            isLong(time) ? between(time) : isLater(time) ? " around \(Units.hour(time.start))" : ""
        }

        var parts: [String] = []
        var begins: [DateInterval] = []
        if let wet = outlook.wet.first,
            let first = outlook.hours.first(where: { $0.precipitation.during.end > wet.start })?.precipitation.during
        {
            let kinds = outlook.hours.filter {
                $0.during.start < wet.end && $0.during.end > wet.start && $0.precipitation.chance >= Forecast.likely
            }.compactMap(\.precipitation.kind)
            let name = Forecast.name(of: Set(kinds))
            parts.append(
                isLong(first)
                    ? "\(name) likely\(between(first))"
                    : isLater(wet)
                        ? "\(name) from about \(Units.hour(wet.start))"
                        : wet.end < outlook.during.end ? "\(name) until about \(Units.hour(wet.end))" : name)
            begins.append(isLong(first) ? first : wet)
        } else if let most = outlook.precipitation, let kind = most.kind, most.chance >= possible {
            parts.append("\(Forecast.name(of: [kind])) possible\(around(most.during))")
            begins.append(most.during)
        }
        if let thunder = outlook.hours.first(where: { $0.thunder.value >= Forecast.thunderCounts })?.thunder.during {
            parts.append(
                "thunder possible"
                    + (isLong(thunder)
                        ? between(thunder) : isLater(thunder) ? " from about \(Units.hour(thunder.start))" : ""))
            begins.append(thunder)
        }
        if !parts.isEmpty { return (parts.joined(separator: ", "), begins.contains(where: isLater)) }
        if outlook.hours.first?.isFoggy == true { return ("foggy", false) }
        return (outlook.clouds >= 0.7 ? "cloudy" : outlook.clouds >= 0.3 ? "partly cloudy" : "clear", false)
    }

    static func isNight(_ time: Date, at place: Coordinate) -> Bool {
        Daylight(on: time, at: place).map { time < $0.sunrise || time >= $0.sunset } ?? false
    }

    // MARK: Hour by hour

    struct Hour: Identifiable, Hashable {
        let id: Date
        /// "Now", or "3 PM".
        let title: String
        /// "41°".
        let temperature: String
        /// From SF Symbols.
        let symbol: String
        /// "60%", from 20% on.
        let chance: String?
        /// The hiker is out then.
        let isDuringHike: Bool
        /// For VoiceOver, all of it.
        let spoken: String
    }

    /// The hours from the start on, 12 of them or as long as the hike takes.
    var hours: [Hour] {
        forecast?.hours.filter { $0.during.end > time.start }.map { hour in
            let isNow = hour.during.start <= now && now < hour.during.end
            let title = isNow ? "Now" : Units.hour(hour.during.start)
            let heat = Units.temperature(hour.temperature)
            let rain = hour.precipitation
            let percent = Int((rain.chance * 100).rounded())
            let name = rain.chance >= Self.possible ? rain.kind.map { Forecast.name(of: [$0]) } : nil
            let long =
                rain.during.duration > 5400
                ? " between \(Units.hour(rain.during.start)) and \(Units.hour(rain.during.end))" : ""
            let isDuringHike =
                isForHike && hour.during.start < time.end && hour.during.end > time.start
            return Hour(
                id: hour.id, title: title, temperature: heat,
                symbol: hour.condition.symbol(isNight: Self.isNight(max(hour.during.start, time.start), at: place)),
                chance: name == nil ? nil : "\(percent)%", isDuringHike: isDuringHike,
                spoken: Units.spoken(
                    [
                        title, heat, hour.condition.words, name.map { "\(percent)% chance of \($0)\(long)" },
                        isDuringHike ? "while you’re out" : nil,
                    ].compactMap(\.self).joined(separator: ", ")))
        } ?? []
    }

    // MARK: From when it is

    struct From: Sendable, Hashable {
        /// "Forecast from 10 AM", or "Old forecast, from 10 PM yesterday".
        let text: String
        /// Too long ago to go by: it goes on Care ground.
        let isOld: Bool

        init(_ age: WeatherAge, now: Date) {
            isOld = age.isOld
            text = "\(isOld ? "Old forecast, from" : "Forecast from") \(Units.hour(age.date, seenAt: now))"
        }
    }

    /// Always next to the line and the hours. Nil without a forecast.
    var from: From? { forecast.map { From($0.age(at: now), now: now) } }

    /// Where it is from, to show with it. The alerts are the Weather Service's own words.
    static let credit = Weather.credit

    // MARK: Alerts

    /// When the alerts are too old, or nobody has looked for any, though there is weather. There can always be newer ones.
    var alertsNotice: String? {
        guard hasWeather else { return nil }
        guard let alertsAge else { return "TrailGood couldn’t read the official weather alerts." }
        guard alertsAge.isOld else { return nil }
        return
            "The official weather alerts were last read at \(Units.hour(alertsAge.date, seenAt: now)). There may be new ones."
    }
}

extension WeatherAlert {
    /// "From 7 PM until 10 AM tomorrow", as far as it is given.
    func when(at now: Date) -> String {
        let start = from > now ? "From \(Units.hour(from, seenAt: now))" : nil
        let end = to.map { "\(start == nil ? "Until" : "until") \(Units.hour($0, seenAt: now))" }
        let words = [start, end].compactMap(\.self)
        return words.isEmpty ? "Out now" : words.joined(separator: " ")
    }

    /// "From NWS Gaylord MI, sent December 26 at 2:17 PM". Their text goes with it word for word: `event`, `text` and `advice`.
    var said: String {
        "From \(source), sent \(sent.formatted(.dateTime.month(.wide).day())) at "
            + Units.clock(sent.timeIntervalSince1970)
    }

    /// Nobody knows for which places it is, so it shows everywhere.
    var placeNotice: String? {
        isPlaced ? nil : "It is for: \(area). TrailGood can’t tell whether that is here."
    }
}

extension Forecast.Condition {
    /// From SF Symbols.
    func symbol(isNight: Bool) -> String {
        switch self {
        case .clear: isNight ? "moon.stars" : "sun.max"
        case .partlyCloudy: isNight ? "cloud.moon" : "cloud.sun"
        case .cloudy: "cloud"
        case .fog: "cloud.fog"
        case .rain: "cloud.rain"
        case .snow: "cloud.snow"
        case .mix, .ice: "cloud.sleet"
        case .thunder: "cloud.bolt.rain"
        }
    }

    var words: String {
        switch self {
        case .clear: "clear"
        case .partlyCloudy: "partly cloudy"
        case .cloudy: "cloudy"
        case .fog: "foggy"
        case .rain: "rain"
        case .snow: "snow"
        case .mix: "rain or snow"
        case .ice: "ice or freezing rain"
        case .thunder: "thunder possible"
        }
    }
}
