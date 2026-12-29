import Foundation

/// The heights along a walk as a line to draw: how far along it is from 0 to 1, and how high from 0, its lowest place, to 1.
public struct HillShape: Sendable, Hashable {
    public struct Point: Sendable, Hashable {
        public var along: Double
        public var height: Double

        public init(along: Double, height: Double) { (self.along, self.height) = (along, height) }
    }

    /// In order, both ends included.
    public let points: [Point]

    /// A walk with less than this between its lowest and its highest place is drawn as flat as it is, m.
    private static let least = 30.0

    /// - Parameter count: So many points at most.
    public init(_ profile: ElevationProfile, count: Int = 90) {
        let low = profile.lowest.height
        let span = max(profile.highest.height - low, Self.least)
        var points = profile.points(count).map {
            Point(along: min(max($0.distance / profile.length, 0), 1), height: min(max(($0.height - low) / span, 0), 1))
        }
        points[points.count - 1].along = 1
        self.points = points
    }

    public func height(at along: Double) -> Double {
        guard let next = points.firstIndex(where: { $0.along >= along }) else { return points.last?.height ?? 0 }
        guard next > 0 else { return points[0].height }
        let (a, b) = (points[next - 1], points[next])
        let part = b.along > a.along ? (along - a.along) / (b.along - a.along) : 1
        return a.height + part * (b.height - a.height)
    }

    /// The line between two places, with a point at each of them.
    public func part(from: Double, to: Double) -> [Point] {
        guard to > from else { return [] }
        return [Point(along: from, height: height(at: from))] + points.filter { $0.along > from && $0.along < to }
            + [Point(along: to, height: height(at: to))]
    }
}
