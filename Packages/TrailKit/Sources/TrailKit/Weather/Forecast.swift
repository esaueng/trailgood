import Foundation

/// The weather forecast for a place, for each hour or few. It says what is likely, and never that something is safe.
///
/// Everything is metric: °C, m/s, mm and cm. Chances and shares go from 0 to 1.
public struct Forecast: Sendable, Hashable {
    /// When the model ran that it comes from. Always show it: "Forecast from 2 PM".
    public let made: Date
    /// In the order of time, without a gap. The first can have begun before now, but none has ended.
    public let hours: [Hour]
    let rain: [Precipitation]
    let thunder: [Chance]
    /// The highest temperature of each daytime, as the source says it.
    let highs: [High]
    /// The values at the start of each hour, and at the end of the last.
    let samples: [Sample]

    /// Older than this it needs a warning, s. The model runs every hour, and a forecast changes little in half a day.
    public static let limit = 12 * 3600.0

    struct High: Sendable, Hashable {
        var during: DateInterval
        var temperature: Double
    }

    struct Sample: Sendable, Hashable {
        var time: Date
        var temperature, feelsLike, wind, gust: Double
    }

    /// How likely something is at any moment of a time. A chance for 6 hours isn't one for each of them.
    public struct Chance: Sendable, Hashable {
        public var value: Double
        public var during: DateInterval
    }

    /// Rain, snow and what is between them.
    public struct Precipitation: Sendable, Hashable {
        public enum Kind: String, Sendable, CaseIterable {
            case rain, snow
            /// Both, or near freezing, where nobody can say which.
            case mix
            /// Freezing rain or sleet can be part of it: the ground can get icy.
            case ice
        }

        /// That at least 0.25 mm falls at some time `during`.
        public var chance: Double
        /// How much falls in that time, mm. Snow counts as the water in it.
        public var water: Double
        /// How much new snow falls in that time, cm.
        public var snow: Double
        /// What falls if anything does. Nil when next to nothing is expected.
        public var kind: Kind?
        /// One hour for the first two days, and 6 hours after that.
        public var during: DateInterval
    }

    public struct Hour: Sendable, Hashable, Identifiable {
        /// One hour for the first two days, and 3 hours after that. The values are those at its start.
        public var during: DateInterval
        public var temperature: Double
        /// With the wind when it is cold, and the humidity when it is hot. Otherwise the temperature.
        public var feelsLike: Double
        /// At 10 m above open ground, m/s. Less in a forest, more on a shore or a ridge.
        public var wind: Double
        public var gust: Double
        /// How much of the sky is covered.
        public var clouds: Double
        /// For the hour, or for the longer time that it is a part of. Look at its `during`.
        public var precipitation: Precipitation
        /// The same.
        public var thunder: Chance
        /// Whether one sees less than 1 km. Nil when the source doesn't say.
        public var isFoggy: Bool?

        public var id: Date { during.start }

        /// One word for it, for a sign. Rain and the like only when it is at least as likely as not.
        public var condition: Condition {
            if thunder.value >= Forecast.thunderCounts { return .thunder }
            if precipitation.chance >= Forecast.likely, let kind = precipitation.kind {
                return switch kind {
                case .rain: .rain
                case .snow: .snow
                case .mix: .mix
                case .ice: .ice
                }
            }
            if isFoggy == true { return .fog }
            // A few clouds still look like a clear sky, and a few gaps like a covered one.
            return clouds >= 0.7 ? .cloudy : clouds >= 0.3 ? .partlyCloudy : .clear
        }
    }

    public enum Condition: String, Sendable, CaseIterable {
        case clear, partlyCloudy, cloudy, fog, rain, snow, mix, ice, thunder
    }

    /// At least as likely as not.
    public static let likely = 0.5
    /// Lightning is so dangerous outside that a smaller chance counts.
    public static let thunderCounts = 0.3

    /// The hour that `now` is in. Nil when the forecast doesn't reach it any more.
    public func hour(at now: Date) -> Hour? { hours.first { $0.during.start <= now && now < $0.during.end } }

    public func age(at now: Date) -> WeatherAge { WeatherAge(made: made, limit: Self.limit, now: now) }

    /// What a time will be like, such as a day or a hike. Nil when the forecast has nothing for it.
    ///
    /// - Parameter likely: From which chance on it counts as raining, for `wet`.
    public func outlook(for time: DateInterval, likely: Double = Forecast.likely) -> Outlook? {
        let hours = hours.filter { $0.during.isPart(of: time) }
        guard let first = hours.first, let last = hours.last,
            let covered = DateInterval(start: first.during.start, end: last.during.end).intersection(with: time)
        else { return nil }
        // What it is when the hike begins and ends lies between two values, and those can be 3 hours apart.
        let samples =
            [sample(at: covered.start), sample(at: covered.end)].compactMap(\.self)
            + samples.filter { covered.start < $0.time && $0.time < covered.end }
        // The highest of a day is higher than at any full hour. It counts where nearly all of its daytime is.
        let highs = highs.filter { $0.during.overlap(with: covered) >= 0.75 * $0.during.duration }.map(\.temperature)
        let rain = rain.filter { $0.during.isPart(of: time) }
        let thunder = thunder.filter { $0.during.isPart(of: time) }
        let clouds = hours.map { ($0.clouds, max($0.during.overlap(with: time), 1)) }
        func amount(_ value: (Precipitation) -> Double) -> Double {
            rain.reduce(0) { $0 + value($1) * $1.during.overlap(with: time) / $1.during.duration }
        }
        let wet = rain.filter { $0.chance >= likely }
        let wettest = rain.max { $0.chance < $1.chance }
        return Outlook(
            made: made, during: covered, isWhole: covered.start <= time.start && covered.end >= time.end,
            low: samples.map(\.temperature).min() ?? first.temperature,
            high: (samples.map(\.temperature) + highs).max() ?? first.temperature,
            feelsLow: samples.map(\.feelsLike).min() ?? first.feelsLike,
            feelsHigh: samples.map(\.feelsLike).max() ?? first.feelsLike,
            wind: samples.map(\.wind).max() ?? first.wind, gust: samples.map(\.gust).max() ?? first.gust,
            clouds: clouds.reduce(0) { $0 + $1.0 * $1.1 } / clouds.reduce(0) { $0 + $1.1 },
            precipitation: wettest.flatMap { $0.kind == nil ? nil : $0 },
            water: amount(\.water), snow: amount(\.snow), kinds: Set(rain.compactMap(\.kind)),
            wet: DateInterval.joined(wet.compactMap { $0.during.intersection(with: time) }),
            thunder: thunder.max { $0.value < $1.value }, hours: hours)
    }

    /// The hour, or few hours, in which rain or snow is likely to begin, and what may fall then. Nil when none is within so long, s, and while it is already
    /// likely now: then it doesn't begin.
    public func nextRain(
        after now: Date, within: TimeInterval
    ) -> (within: DateInterval, kinds: Set<Precipitation.Kind>)? {
        let time = DateInterval(start: now, duration: within)
        guard let outlook = outlook(for: time), let first = outlook.wet.first, first.start > now,
            let begins = rain.first(where: { $0.chance >= Self.likely && $0.during.overlap(with: first) > 0 })?.during
        else { return nil }
        // What it turns into later is not what begins then.
        let kinds = rain.filter { $0.chance >= Self.likely && $0.during.overlap(with: begins) > 0 }.compactMap(\.kind)
        return (begins, Set(kinds))
    }

    /// The same for thunder, from the chance on that counts for it.
    public func nextThunder(after now: Date, within: TimeInterval) -> DateInterval? {
        let end = now.addingTimeInterval(within)
        let first = thunder.first { $0.value >= Self.thunderCounts && $0.during.end > now }
        return first.flatMap { $0.during.start > now && $0.during.start < end ? $0.during : nil }
    }

    private func sample(at time: Date) -> Sample? {
        guard let next = samples.firstIndex(where: { $0.time >= time }) else { return nil }
        guard next > 0, samples[next].time > time else { return samples[next].time == time ? samples[next] : nil }
        let (a, b) = (samples[next - 1], samples[next])
        let share = time.timeIntervalSince(a.time) / b.time.timeIntervalSince(a.time)
        func between(_ value: (Sample) -> Double) -> Double { value(a) + (value(b) - value(a)) * share }
        return Sample(
            time: time, temperature: between(\.temperature), feelsLike: between(\.feelsLike), wind: between(\.wind),
            gust: between(\.gust))
    }

    /// A day by the phone's calendar, from midnight to midnight. Of today only what is left of it.
    public func day(_ date: Date, calendar: Calendar = .current, likely: Double = Forecast.likely) -> Outlook? {
        calendar.dateInterval(of: .day, for: date).flatMap { outlook(for: $0, likely: likely) }
    }
}

/// What a day or a hike will be like, from a forecast.
public struct Outlook: Sendable, Hashable {
    /// When the model ran that it comes from.
    public let made: Date
    /// What it is for. Shorter than what was asked for when the forecast doesn't have all of that.
    public let during: DateInterval
    /// The forecast has all of the time that was asked for. When not, say so: the rest isn't known.
    public let isWhole: Bool
    /// °C, as the forecast has them. Of a day, `high` is what the source calls the high.
    public let low, high: Double
    public let feelsLow, feelsHigh: Double
    /// The strongest, m/s.
    public let wind, gust: Double
    public let clouds: Double
    /// The hour, or few hours, in which rain or snow is most likely, with that chance. Never a chance for the whole time: the
    /// source gives none, and it would be higher. Nil when next to nothing is expected.
    public let precipitation: Forecast.Precipitation?
    /// About how much falls in all, mm of water, and cm of new snow.
    public let water, snow: Double
    /// Everything that may fall.
    public let kinds: Set<Forecast.Precipitation.Kind>
    /// When rain or snow is likely: from when it starts to when it stops, to the hour, or to 6 hours later on.
    public let wet: [DateInterval]
    /// The hour, or few hours, in which thunder is most likely.
    public let thunder: Forecast.Chance?
    public let hours: [Forecast.Hour]

    public func age(at now: Date) -> WeatherAge { WeatherAge(made: made, limit: Forecast.limit, now: now) }
}

extension DateInterval {
    /// s.
    func overlap(with other: DateInterval) -> TimeInterval { intersection(with: other)?.duration ?? 0 }

    /// Something that only touches a time at its end isn't in it. A moment is in what it is the start of.
    func isPart(of time: DateInterval) -> Bool {
        time.duration > 0 ? overlap(with: time) > 0 : start <= time.start && time.start < end
    }

    /// Those that follow each other without a gap as one.
    static func joined(_ times: [DateInterval]) -> [DateInterval] {
        times.sorted().reduce(into: []) { joined, time in
            if let last = joined.last, time.start <= last.end {
                joined[joined.count - 1].end = max(last.end, time.end)
            } else {
                joined.append(time)
            }
        }
    }
}
