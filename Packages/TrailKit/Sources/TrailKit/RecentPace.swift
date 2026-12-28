import Foundation

/// How fast the hiker has been over about the last three minutes on the move. Shorter would jump about with GPS and with each
/// little hill, and longer would be about somewhere else.
struct RecentPace: Sendable {
    /// So long, s.
    private static let window = 180.0
    /// Nothing is said before this much of it, s and m.
    private static let leastTime = 45.0
    static let least = 50.0
    /// A walk from longer ago than this, s, is not how fast the hiker is now.
    private static let old = 420.0
    /// Slower than this, m/s, for this long, s, is standing still.
    private static let slow = 0.3
    private static let standing = 10.0
    /// With no speed measured, it is standing still after this long with no move that counts, s.
    private static let unmoved = 45.0

    private var moves: [(at: Double, distance: Double, time: Double)] = []
    private var slowSince: Double?

    mutating func note(speed: Double?, at time: Double) {
        guard let speed else { return }
        slowSince = speed < Self.slow ? slowSince ?? time : nil
    }

    mutating func add(_ distance: Double, in time: Double, at now: Double) {
        moves.append((now, distance, time))
        // Whole moves, so that together they are at least as long as the window.
        var kept = moves.reduce(0) { $0 + $1.time }
        while let first = moves.first, kept - first.time >= Self.window || now - first.at > Self.old {
            kept -= first.time
            moves.removeFirst()
        }
    }

    /// s for each metre. Nil when the hiker isn't walking, or hasn't for long enough.
    func pace(at now: Double) -> Double? {
        if let slowSince, now - slowSince >= Self.standing { return nil }
        guard let last = moves.last, now - last.at < Self.unmoved else { return nil }
        let (distance, time) = moves.reduce((0, 0)) { ($0.0 + $1.distance, $0.1 + $1.time) }
        return distance >= Self.least && time >= Self.leastTime ? time / distance : nil
    }
}
