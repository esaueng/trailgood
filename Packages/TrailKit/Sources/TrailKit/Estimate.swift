import Foundation

/// How long it still takes and when that is, as rough as it is known: to 5 minutes, and to a quarter hour from about an
/// hour on.
public struct Estimate: Sendable, Hashable {
    /// How long it still takes, s.
    public private(set) var time: Double
    /// When that is, Unix seconds.
    public private(set) var finish: Double
    /// When it is at the soonest and at the latest, about eight times out of ten. Rounded away from `finish`, so that they
    /// promise no more than is known. Nil when nobody knows.
    public private(set) var soonest: Double?
    public private(set) var latest: Double?

    public init(_ time: Double, at now: Double) {
        let step = Self.step(time)
        self.time = max((time / step).rounded(), 1) * step
        finish = ((now + Self.toFinish(time, shown: self.time)) / step).rounded() * step
    }

    public init(_ forecast: TimeForecast, at now: Double) {
        self.init(forecast.time, at: now)
        let step = Self.step(forecast.time)
        soonest = min(((now + forecast.shortest) / step).rounded(.down) * step, finish)
        latest = max(((now + forecast.longest) / step).rounded(.up) * step, finish)
    }

    /// The next estimate, and as calm.
    public func next(_ forecast: TimeForecast, at now: Double) -> Estimate {
        var next = next(forecast.time, at: now)
        let new = Estimate(forecast, at: now)
        let step = Self.step(forecast.time)
        (next.soonest, next.latest) = (new.soonest, new.latest)
        if step == Self.step(time) {
            // Each is up to a step away from what it was rounded from, so half of one in the middle.
            if let soonest, abs(now + forecast.shortest - step / 2 - soonest) < step * 0.7 { next.soonest = soonest }
            if let latest, abs(now + forecast.longest + step / 2 - latest) < step * 0.7 { next.latest = latest }
        }
        next.soonest = next.soonest.map { min($0, next.finish) }
        next.latest = next.latest.map { max($0, next.finish) }
        return next
    }

    /// The next estimate. What is shown stays until it is clearly out, so that it doesn't go back and forth.
    public func next(_ time: Double, at now: Double) -> Estimate {
        var next = Estimate(time, at: now)
        let limit = Self.step(time) * 0.7
        if Self.step(time) == Self.step(self.time) {
            if abs(time - self.time) < limit { next.time = self.time }
            let toFinish = Self.toFinish(time, shown: next.time)
            next.finish = ((now + toFinish) / Self.step(time)).rounded() * Self.step(time)
            if abs(now + toFinish - finish) < limit { next.finish = finish }
        }
        return next
    }

    /// How long it still takes at the least and at the most, s, as `soonest` and `latest` have it. Nil when nobody knows.
    public func range(at now: Double) -> (least: Double, most: Double)? {
        guard let soonest, let latest, latest > now else { return nil }
        return (max(soonest - now, 0), latest - now)
    }

    /// Someone who sees "15 min" at 2:24 adds it up, so the two have to fit. Nobody does with hours, and there the
    /// rounded time would be out by more.
    private static func toFinish(_ time: Double, shown: Double) -> Double { step(time) == 300 ? shown : time }

    /// From 52½ minutes on the nearest quarter hour is an hour.
    private static func step(_ time: Double) -> Double { time < 3150 ? 300 : 900 }
}
