import Foundation

/// Something that comes later on a hike, told while there is still time to turn around. It is never about the trail: that is up
/// to `HikeTracker`, and goes before all of these.
public enum Caution: Sendable, Hashable {
    /// It gets dark about when the hiker is back, or before. With how long the way back takes, s, when that is known.
    case dark(at: Date, back: Double?)
    /// Rain or snow is likely from then on, by a forecast made at that time.
    /// Nobody knows when in that time it begins: an hour, or six of them later on.
    case rain(within: DateInterval, kinds: Set<Forecast.Precipitation.Kind>, made: Date, back: Double?)
    case thunder(within: DateInterval, made: Date, back: Double?)
    /// An official one, in its own words.
    case alert(WeatherAlert)
    /// How much is left, 0 to 1.
    case battery(Double, back: Double?)

    public enum Kind: String, Sendable, CaseIterable { case dark, weather, battery }

    public var kind: Kind {
        switch self {
        case .dark: .dark
        case .rain, .thunder, .alert: .weather
        case .battery: .battery
        }
    }
}

/// Watches what is coming during one hike, and says each thing once. It only knows what it is given, asks for nothing, and
/// changes nothing about the hike.
public struct Lookout: Sendable {
    /// How it is now.
    public struct Now: Sendable {
        public var time: Date
        public var place: Coordinate
        /// How long the hiker has been out, s.
        public var out: Double
        /// To the end of the walk. Nil without one.
        public var end: TimeForecast?
        /// Back to the start. Nil when no way is known.
        public var back: TimeForecast?
        /// The hiker is on the way back.
        public var isGoingBack: Bool
        /// The last on the phone. It is never asked for a newer one here.
        public var forecast: Forecast?
        /// The worst first, also those for other places. Nil until they are read from the phone.
        public var alerts: [WeatherAlert]?
        /// 0 to 1. Nil when nobody knows, and while the device is charging.
        public var battery: Double?

        public init(
            time: Date, place: Coordinate, out: Double, end: TimeForecast? = nil, back: TimeForecast? = nil,
            isGoingBack: Bool = false, forecast: Forecast? = nil, alerts: [WeatherAlert]? = nil, battery: Double? = nil
        ) {
            (self.time, self.place, self.out, self.end, self.back) = (time, place, out, end, back)
            (self.isGoingBack, self.forecast, self.alerts, self.battery) = (isGoingBack, forecast, alerts, battery)
        }
    }

    /// Turning around takes a moment, and nobody does it at once, s.
    static let spare = 900.0
    /// Rain is told this long before it begins, s.
    static let ahead = 3600.0
    /// An older forecast says nothing about the next hour, s.
    static let oldForecast = 86_400.0
    /// Rain that begins this much earlier or later is still the same, s.
    static let sameRain = 7200.0
    /// The battery has to last this much longer than the way back takes.
    static let batterySpare = 1.25
    /// At this much it is low, however long it lasts. A little sooner when no way back is known.
    static let low = (withWayBack: 0.15, without: 0.2)
    /// How fast it runs down is known after this long, s, and this much.
    static let drain = (time: 1200.0, share: 0.04)

    private var hasToldDark = false
    private var hasToldBattery = false
    private var rainTold: Date?
    private var thunderTold: Date?
    /// Those the hiker could see before the start, and those that were told.
    private var knownAlerts: Set<WeatherAlert.ID> = []
    private var full: (level: Double, at: Date)?

    public init() {}

    /// The alerts that were on the phone when the hike began, which are on the page of the trail. Those that hold already aren't told
    /// again. Any that come later are, also when there were none at all before.
    public mutating func begin(with alerts: [WeatherAlert], at time: Date) {
        knownAlerts.formUnion(alerts.filter { $0.from <= time }.map(\.id))
    }

    /// What to tell now: one thing, the most urgent. The others come with the next looks. Ask only while nothing is
    /// being said about the trail.
    ///
    /// - Parameters:
    ///   - kinds: Those the hiker wants.
    ///   - current: What is still being told. Only an official alert goes before it, and not before another one.
    public mutating func look(_ now: Now, for kinds: Set<Caution.Kind>, over current: Caution? = nil) -> Caution? {
        noteBattery(now)
        if case .alert = current { return nil }
        if kinds.contains(.weather), let alert = alert(now) { return alert }
        guard current == nil else { return nil }
        if kinds.contains(.weather), let thunder = thunder(now) { return thunder }
        if kinds.contains(.dark), let dark = dark(now) { return dark }
        if kinds.contains(.battery), let battery = battery(now) { return battery }
        return kinds.contains(.weather) ? rain(now) : nil
    }

    // MARK: Dark

    private mutating func dark(_ now: Now) -> Caution? {
        guard !hasToldDark, let light = Daylight(on: now.time, at: now.place) else { return nil }
        let rest = light.lastLight.timeIntervalSince(now.time)
        // Whoever goes out in the dark knows that it is.
        guard rest > 0 else { return nil }
        let isLate: Bool
        if now.isGoingBack {
            isLate = now.back.map { $0.longest > rest } ?? false
        } else if let end = now.end, end.longest <= rest {
            isLate = false
        } else {
            // Without a way back it is about as far back as it was here.
            isLate = (now.back?.longest ?? now.out) + Self.spare >= rest
        }
        guard isLate else { return nil }
        hasToldDark = true
        return .dark(at: light.lastLight, back: now.back?.time)
    }

    // MARK: Weather

    /// Whether the hiker is still out then. When nobody knows how long they are, they may be.
    private func isOut(at time: Date, _ now: Now) -> Bool {
        guard let rest = now.isGoingBack ? now.back : now.end else { return true }
        return time < now.time.addingTimeInterval(rest.longest)
    }

    private func forecast(_ now: Now) -> Forecast? {
        now.forecast.flatMap { (-600...Self.oldForecast).contains(now.time.timeIntervalSince($0.made)) ? $0 : nil }
    }

    private mutating func rain(_ now: Now) -> Caution? {
        guard let forecast = forecast(now), let rain = forecast.nextRain(after: now.time, within: Self.ahead),
            isOut(at: rain.within.start, now), !Self.isSame(rain.within.start, rainTold)
        else { return nil }
        rainTold = rain.within.start
        return .rain(within: rain.within, kinds: rain.kinds, made: forecast.made, back: now.back?.time)
    }

    private mutating func thunder(_ now: Now) -> Caution? {
        guard let forecast = forecast(now), let thunder = forecast.nextThunder(after: now.time, within: Self.ahead),
            isOut(at: thunder.start, now), !Self.isSame(thunder.start, thunderTold)
        else { return nil }
        // Nobody needs to hear of the rain in it too.
        (thunderTold, rainTold) = (thunder.start, thunder.start)
        return .thunder(within: thunder, made: forecast.made, back: now.back?.time)
    }

    private static func isSame(_ start: Date, _ told: Date?) -> Bool {
        told.map { abs(start.timeIntervalSince($0)) < sameRain } ?? false
    }

    /// Only the severe ones. The others are on the page of the trail. Also when the hiker will likely be back before it begins: it
    /// matters on the way home too, and nobody knows for sure.
    private mutating func alert(_ now: Now) -> Caution? {
        let next = now.alerts?.first { alert in
            [.extreme, .severe].contains(alert.severity) && !knownAlerts.contains(alert.id)
                && alert.lastKnown > now.time && alert.from <= now.time.addingTimeInterval(Self.ahead)
                && alert.covers(now.place)
        }
        guard let next else { return nil }
        knownAlerts.insert(next.id)
        return .alert(next)
    }

    // MARK: Battery

    private mutating func noteBattery(_ now: Now) {
        guard let level = now.battery else { return full = nil }
        // Charged in between, it begins anew.
        if full == nil || level > full?.level ?? 0 { full = (level, now.time) }
    }

    /// How long the battery lasts as it goes now, s. Nil until that is known.
    private func lasts(_ now: Now) -> Double? {
        guard let full, let level = now.battery else { return nil }
        let (used, time) = (full.level - level, now.time.timeIntervalSince(full.at))
        return used >= Self.drain.share && time >= Self.drain.time ? level / used * time : nil
    }

    private mutating func battery(_ now: Now) -> Caution? {
        guard !hasToldBattery, let level = now.battery else { return nil }
        let need = (now.back?.longest ?? now.out) * Self.batterySpare + Self.spare
        guard
            level <= (now.back == nil ? Self.low.without : Self.low.withWayBack)
                || lasts(now).map({ $0 < need }) == true
        else { return nil }
        hasToldBattery = true
        return .battery(level, back: now.back?.time)
    }
}
