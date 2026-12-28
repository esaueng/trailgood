import Foundation
import WaterKit

/// The weather for all of Michigan as it is on the phone: forecast, rain map and alerts.
///
/// It is always there for the whole state, and a place is looked up here. So nobody else learns which place that is.
public final class Weather: Sendable {
    public enum Part: String, Sendable, CaseIterable { case forecast, rain, alerts }

    /// To show wherever the weather is. It is made from the data of the Weather Service and isn't theirs any more, so never call
    /// it their forecast. The texts of alerts are theirs.
    public static let credit = "Made from NOAA data"

    /// Only grows.
    let number: Int
    /// When it was put on the server. What is in it is older: each part has a time of its own.
    public let published: Date
    /// When it came onto this device, also after the app was closed.
    public let cameAt: Date
    /// Nil when there is none. Reading it takes little memory: a look at a place unpacks only what is around it.
    public let rain: RainMap?
    public let alerts: WeatherAlerts?
    private let grid: ForecastGrid?
    let index: WeatherIndex

    /// - Parameter parts: Those that this device wants.
    init(
        _ index: WeatherIndex, parts: Set<Part>, in store: LibraryStore, cameAt: Date = .now
    ) throws(LibraryProblem) {
        func url(_ part: Part) throws(LibraryProblem) -> URL? {
            guard parts.contains(part), let file = index.parts[part]?.file else { return nil }
            guard let url = store.url(of: file) else { throw .damaged(file.name) }
            return url
        }
        (number, published, self.index, self.cameAt) = (index.edition, index.published, index, cameAt)
        if let url = try url(.forecast) { grid = try ForecastGrid(url) } else { grid = nil }
        if let url = try url(.rain) { rain = try RainMap(url) } else { rain = nil }
        if parts.contains(.alerts), let file = index.parts[.alerts]?.file {
            guard let list = try? JSONDecoder().decode(AlertList.self, from: store.read(file)) else {
                throw .damaged(file.name)
            }
            guard list.format == 1 else { throw .newerFormat }
            alerts = list.value
        } else {
            alerts = nil
        }
    }

    /// When the forecast was made, for all of the state. Nil without one.
    public var forecastMade: Date? { grid?.run }

    /// The forecast for a place, for every hour or few that isn't over at `from` and begins before `to`. Nil when there is none for
    /// that place or that time, such as when the phone had no connection for a week.
    public func forecast(at place: Coordinate, from: Date, to: Date) throws(LibraryProblem) -> Forecast? {
        guard let grid, let around = try grid.around(place) else { return nil }
        func values(_ field: ForecastGrid.Field) throws(LibraryProblem) -> [Double] {
            try grid.values(of: field, around)
        }

        let (chance, water, snow) = (try values(.chance), try values(.water), try values(.snow))
        let kinds = try grid.names(of: .kind, around, skipping: "none")
        let rain = grid.times(of: .chance).enumerated().map { number, time in
            // The same limit as where the kind is made: under it there is none.
            let kind =
                chance[number] >= 2.5 ? kinds[number].map { Forecast.Precipitation.Kind(rawValue: $0) ?? .mix } : nil
            return Forecast.Precipitation(
                chance: chance[number] / 100, water: water[number], snow: snow[number], kind: kind,
                during: DateInterval(start: time.from, end: time.to))
        }
        let thunder = zip(grid.times(of: .thunder), try values(.thunder)).map { time, value in
            Forecast.Chance(value: value / 100, during: DateInterval(start: time.from, end: time.to))
        }
        let highs = zip(grid.times(of: .high), try values(.high)).map { time, value in
            Forecast.High(during: DateInterval(start: time.from, end: time.to), temperature: value)
        }
        let fog = Dictionary(
            zip(grid.times(of: .fog).map(\.from), try grid.names(of: .fog, around).map { $0 == "yes" }),
            uniquingKeysWith: { first, _ in first })
        let (temperature, feels) = (try values(.temperature), try values(.feels))
        let (wind, gust, clouds) = (try values(.wind), try values(.gust), try values(.clouds))
        let times = grid.times(of: .temperature).map(\.from)
        var hours: [Forecast.Hour] = []
        var samples: [Forecast.Sample] = []
        func sample(_ number: Int) -> Forecast.Sample {
            // Rounded each by itself, the gusts can come out below the wind.
            .init(
                time: times[number], temperature: temperature[number], feelsLike: feels[number], wind: wind[number],
                gust: max(gust[number], wind[number]))
        }
        // The last one is only the end of the one before.
        for number in times.indices.dropLast() {
            let during = DateInterval(start: times[number], end: times[number + 1])
            guard during.end > from, during.start < to || during.start == from,
                let rain = rain.first(where: { $0.during.start <= during.start && during.start < $0.during.end }),
                let thunder = thunder.first(where: { $0.during.start <= during.start && during.start < $0.during.end })
            else { continue }
            let start = sample(number)
            samples = samples.dropLast() + [start, sample(number + 1)]
            hours.append(
                .init(
                    during: during, temperature: start.temperature, feelsLike: start.feelsLike, wind: start.wind,
                    gust: start.gust, clouds: min(clouds[number] / 100, 1), precipitation: rain, thunder: thunder,
                    isFoggy: fog[during.start]))
        }
        guard let first = hours.first, let last = hours.last else { return nil }
        let all = DateInterval(start: first.during.start, end: last.during.end)
        return Forecast(
            made: grid.run, hours: hours, rain: rain.filter { $0.during.overlap(with: all) > 0 },
            thunder: thunder.filter { $0.during.overlap(with: all) > 0 }, highs: highs, samples: samples)
    }

    /// What it will be like on a hike. Nil when the forecast has nothing for that time. Look at `isWhole` too.
    public func hike(at place: Coordinate, start: Date, duration: TimeInterval) throws(LibraryProblem) -> Outlook? {
        let time = DateInterval(start: start, duration: max(duration, 0))
        return try forecast(at: place, from: time.start, to: time.end)?.outlook(for: time)
    }

    /// The alerts for a place that hold at any moment of a time, the worst first. Nil when nobody has looked for alerts, which isn't
    /// the same as none. `alerts.read` says when that was.
    public func alerts(at place: Coordinate, during time: DateInterval) -> [WeatherAlert]? {
        alerts?.at(place, during: time)
    }

    /// Reads all of it once, before it takes the place of one that works.
    func check() throws {
        try grid?.check()
        try rain?.check()
    }
}
