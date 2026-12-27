import Foundation

/// How old what we know about closures is, and when that is too old to go by.
///
/// The data project reads the closures twice a day. So a week means that the phone had no connection for long, or that
/// something is wrong there, and in a week a trail can close.
public enum ClosureAge: Sendable, Hashable {
    /// Read at this time.
    case recent(Date)
    /// Read at this time, which is too long ago: what isn't listed as closed may be by now.
    case old(Date)
    /// No source reports closures.
    case unknown

    /// Older than this is too old, s.
    public static let limit = 7 * 86_400.0

    public init(read: Date?, now: Date) {
        guard let read else {
            self = .unknown
            return
        }
        let age = now.timeIntervalSince(read)
        // Read tomorrow: then the phone's clock is wrong, and nobody knows how old it is.
        self = (-86_400...Self.limit).contains(age) ? .recent(read) : .old(read)
    }

    public var isOld: Bool { if case .old = self { true } else { false } }
}

extension Hike.Access {
    /// How old the closures of this hike are.
    public func age(at now: Date) -> ClosureAge { ClosureAge(read: asOf, now: now) }
}

extension Edition {
    /// When the closures of the state were last read, by the source for which that is longest ago. The other sources, such
    /// as for the trails themselves, are read less often and say nothing about closures.
    public var closuresRead: Date {
        let sources = read.filter { $0.key.contains("closure") || $0.key.contains("reroute") }
        // Never later than it was published, whatever a source says.
        return min((sources.isEmpty ? read : sources).values.min() ?? published, published)
    }

    public func closureAge(at now: Date) -> ClosureAge { ClosureAge(read: closuresRead, now: now) }
}
