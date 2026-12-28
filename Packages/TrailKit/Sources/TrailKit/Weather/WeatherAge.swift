import Foundation

/// How old a part of the weather is, and when that is too old to go by.
///
/// The data project makes new weather about every hour, but only when GitHub starts it, and the phone gets it only with a
/// connection. So what is on the phone can be hours old, and a screen always says how old.
public enum WeatherAge: Sendable, Hashable {
    /// From this time.
    case recent(Date)
    /// From this time, which is too long ago to go by without a warning.
    case old(Date)

    public init(made: Date, limit: TimeInterval, now: Date) {
        // From the future: then the phone's clock is wrong, and nobody knows how old it is.
        self = (-600...limit).contains(now.timeIntervalSince(made)) ? .recent(made) : .old(made)
    }

    public var isOld: Bool { if case .old = self { true } else { false } }
    public var date: Date {
        switch self {
        case .recent(let date), .old(let date): date
        }
    }
}
