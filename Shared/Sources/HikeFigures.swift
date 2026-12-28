import Foundation
import TrailKit

/// The three numbers of the sheet during a hike: what is left, when that is done, and the hiker's pace. When nobody can say
/// how far it still is they are what is sure instead: how far and how long the hiker has walked, and how far back it is.
struct HikeFigures: Hashable {
    struct Figure: Hashable, Identifiable {
        /// "1.5 mi", or a dash for what isn't known now.
        let value: String
        /// "left".
        let name: String
        /// For VoiceOver, both together.
        let spoken: String

        var id: String { name }

        fileprivate init(_ value: String?, _ name: String, spoken: String? = nil) {
            (self.value, self.name) = (value ?? "–", name)
            self.spoken = "\(spoken ?? value.map(Units.spoken) ?? "Not known"), \(name)"
        }
    }

    let all: [Figure]

    /// - Parameters:
    ///   - duration: How long the hike has lasted without breaks, s.
    ///   - isLocated: False while the phone gives no place at all. Then nobody knows how far it still is.
    init(
        _ guidance: Guidance, _ estimate: Estimate?, _ tracker: HikeTracker, duration: Double, isLocated: Bool = true
    ) {
        let pace = Figure(
            tracker.currentPace.map { Units.pace($0) }, "your pace, \(Units.paceName)",
            spoken: tracker.currentPace.map { Units.paceSpoken($0) })
        let finish = estimate.map { Units.clock($0.finish) }
        /// Without the hills in it nobody may take it for more.
        func about(_ name: String) -> String {
            guidance.forecast?.isClimbKnown == false ? "\(name), about, on level ground" : "\(name), about"
        }
        switch guidance.now {
        case .onRoute(let place) where isLocated:
            all = [Figure(Units.short(place.left), "left"), Figure(finish, about("finish")), pace]
        case .wayBack where isLocated, .wayBackOnMap where isLocated:
            all = [
                Figure(guidance.wayBack.map { Units.short($0.length) }, "back"), Figure(finish, about("there")), pace,
            ]
        default:
            all = [
                Figure(Units.long(tracker.distance), "hiked"),
                Figure(
                    Units.time(duration), "time",
                    spoken: Duration.seconds(duration).formatted(.units(allowed: [.hours, .minutes], width: .wide))),
                Figure(guidance.wayBack.map { Units.short($0.length) }, "back"),
            ]
        }
    }
}

/// The time of a hike, for the sheet when it is pulled up. Each is nil when nobody can say it.
struct HikeTimes: Hashable {
    /// "40 min to go".
    let toGo: String?
    /// "35 to 45 min": about eight times out of ten it takes that long.
    let range: String?
    /// "1 h 35 min", how long the hike has lasted without breaks.
    let walked: String
    /// "26:15", on the move. `Units.paceName` says what for.
    let average: String?
    /// "26 minutes 15 seconds a mile".
    let averageSpoken: String?

    init(_ estimate: Estimate?, _ tracker: HikeTracker, duration: Double, at now: Double) {
        toGo = estimate.map { "\(Units.duration(hours: $0.time / 3600)) to go" }
        range = estimate?.range(at: now).map { Units.duration(from: $0.least, to: $0.most) }
        walked = Units.span(duration)
        average = tracker.averagePace.map { Units.pace($0) }
        averageSpoken = tracker.averagePace.map { Units.paceSpoken($0) }
    }
}

/// The weather around a hike under way, from what is on the device. The watch has none.
struct HikeWeather: Sendable, Hashable {
    var forecast: Forecast?
    /// Those that hold in the next hours, the worst first.
    var alerts: [WeatherAlert] = []
    /// When it came onto the phone. Nil when it was there already as the app opened.
    var cameAt: Date?

    /// The alerts that were on the page of the trail when the hike began. Those of weather that came later are news, however soon
    /// after the start it came.
    func alertsKnown(at start: Date) -> [WeatherAlert] { cameAt.map { $0 > start } ?? false ? [] : alerts }
}

/// Something that comes while the hiker is out, or soon after: rain, sunset, the end.
struct Upcoming: Identifiable, Hashable {
    enum Kind: Hashable { case rain, thunder, sunset, end }

    let kind: Kind
    let at: Date
    /// "Rain", "Thunder possible", "Sunset", or "End of the walk".
    let title: String
    /// "about 3 PM". Only the sun is on time.
    let time: String

    var id: Kind { kind }
    /// From SF Symbols.
    var symbol: String {
        switch kind {
        case .rain: title == "Snow" ? "cloud.snow" : "cloud.rain"
        case .thunder: "cloud.bolt.rain"
        case .sunset: "sunset"
        case .end: "flag.checkered"
        }
    }

    /// Rain is looked for this far ahead, s.
    static let look = 6 * 3600.0

    /// The first comes first. What has begun already isn't ahead any more.
    ///
    /// - Parameters:
    ///   - finish: When the hiker is at the end of the walk, or back at the start.
    ///   - isBack: It is the start, and not the end of a walk.
    static func all(
        at now: Date, place: Coordinate?, weather: HikeWeather?, finish: Date?, isBack: Bool
    ) -> [Upcoming] {
        var all: [Upcoming] = []
        if let rain = weather?.forecast?.nextRain(after: now, within: look) {
            let name = Forecast.name(of: rain.kinds)
            all.append(
                .init(
                    kind: .rain, at: rain.within.start, title: name.prefix(1).uppercased() + name.dropFirst(),
                    time: Forecast.about(rain.within)))
        }
        if let thunder = weather?.forecast?.nextThunder(after: now, within: look) {
            all.append(
                .init(
                    kind: .thunder, at: thunder.start, title: "Thunder possible", time: Forecast.about(thunder)))
        }
        if let place, let sunset = Daylight(on: now, at: place)?.sunset, sunset > now {
            all.append(
                .init(kind: .sunset, at: sunset, title: "Sunset", time: Units.clock(sunset.timeIntervalSince1970)))
        }
        if let finish, finish > now {
            all.append(
                .init(
                    kind: .end, at: finish, title: isBack ? "Back at the start" : "End of the walk",
                    time: "about \(Units.clock(finish.timeIntervalSince1970))"))
        }
        return all.sorted { $0.at < $1.at }
    }
}

extension Forecast {
    /// One hour can be named. Of six nobody knows which.
    static func isLong(_ time: DateInterval) -> Bool { time.duration > 5400 }

    /// "at about 3 PM", or "between 3 PM and 9 PM" where the forecast only has several hours as one.
    static func at(_ time: DateInterval) -> String {
        isLong(time) ? "between \(Units.hour(time.start)) and \(Units.hour(time.end))" : "at about \(Units.hour(time.start))"
    }

    /// The same without "at", next to a name.
    static func about(_ time: DateInterval) -> String {
        isLong(time) ? at(time) : "about \(Units.hour(time.start))"
    }

    /// "rain", as it is in the middle of a sentence.
    static func name(of kinds: Set<Precipitation.Kind>) -> String {
        if kinds.contains(.ice) { return kinds == [.ice] ? "ice or freezing rain" : "rain or ice" }
        return kinds == [.snow] ? "snow" : kinds == [.rain] || kinds.isEmpty ? "rain" : "rain or snow"
    }
}
