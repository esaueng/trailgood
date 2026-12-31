import Foundation
import WaterKit

/// The walk of a hike on which a part is closed, only to show where that part is.
///
/// Such a hike has no `course`, as nobody is led over a closed part, and what is left of it is never told: the hiker turns around
/// there. But where the closed part is, and where the hiker is on the walk, is known all the same.
public struct ClosedWalk: Sendable {
    private var progress: RouteProgress
    /// Along the course, m.
    private let closed: [ClosedRange<Double>]
    private let heights: ElevationProfile?

    /// Nil for a hike with nothing closed, where nobody can say what is, and where there is no one way to walk it. It takes a
    /// moment, so not in the middle of drawing.
    public init?(_ hike: Hike) {
        guard hike.route == nil, !hike.isShut else { return nil }
        let shut = TrailGraph(hike: hike).edges.filter(\.isClosed)
        guard !shut.isEmpty else { return nil }
        var open = hike
        (open.access, open.sections) = (.unknown, [])
        guard let course = open.course else { return nil }
        // The course goes over every stretch between two junctions as a whole, so its middle tells where all of it is.
        closed =
            shut.flatMap { edge in
                course.passes(near: edge.point(at: edge.length / 2), within: Self.width).map {
                    max($0.offset - edge.length / 2, 0)...min($0.offset + edge.length / 2, course.length)
                }
            }.sorted { $0.lowerBound < $1.lowerBound }
        guard !closed.isEmpty else { return nil }
        progress = RouteProgress(course: course)
        heights = hike.elevation(along: course)
    }

    /// Goes on from where the hiker is, once a part turns out to be closed during the hike.
    ///
    /// - Parameters:
    ///   - tracker: It has followed the walk until now, unless a part of that was closed before.
    ///   - before: Then this has.
    public mutating func goOn(from tracker: HikeTracker, or before: ClosedWalk?) {
        if let known = tracker.progress ?? before?.progress { progress = known }
    }

    /// The same line, though perhaps not to the last bit, m.
    private static let width = 3.0

    /// A fix that belongs to the hike, in the order in which they came.
    public mutating func ingest(_ fix: GPSFix) {
        guard fix.horizontalAccuracy ?? 0 <= HikeTracker.Config().maximumAccuracy else { return }
        progress.ingest(fix)
    }

    /// Where the hiker began on the course and which way they go, m.
    private var begin: (offset: Double, isForward: Bool, gone: Double, total: Double) {
        guard let (offset, isForward) = progress.place, let left = progress.left else {
            return (0, true, 0, progress.course.length)
        }
        let total = max(progress.total, left)
        let gone = total - left
        return (isForward ? offset - gone : offset + gone, isForward, gone, total)
    }

    /// The walk as the hiker walks it. Without a place on it until they have come to it, and while they are away from it.
    public var line: WalkLine {
        let (start, isForward, gone, total) = begin
        let length = progress.course.length
        let parts = closed.flatMap { part -> [ClosedRange<Double>] in
            let (near, far) =
                isForward
                ? (part.lowerBound - start, part.upperBound - start)
                : (start - part.upperBound, start - part.lowerBound)
            // A round that was begun somewhere on it goes on over the beginning of its line.
            let rounds = progress.course.isClosed ? [-length, 0, length] : [0]
            return rounds.compactMap { round in
                let (from, to) = (max(near + round, 0), min(far + round, total))
                return from < to ? from / total...to / total : nil
            }
        }
        let isOn = progress.hasJoined && !progress.isOff
        return WalkLine(here: isOn ? gone / total : nil, closed: parts.sorted { $0.lowerBound < $1.lowerBound })
    }

    /// How long the walk is, m.
    public var length: Double { begin.total * progress.course.scale }

    /// How far it is along the walk to the next closed part, m. Only once it is sure which way round the hiker goes, and nil when
    /// there is none ahead.
    public var closedAhead: Double? {
        guard progress.isUnderWay, let next = line.nextClosed else { return nil }
        return next * length
    }

    /// Which way along the walk the way back goes, as `WalkLine` has it.
    public func way(back: TrailGraph.Way) -> WalkLine.Way? {
        line.way(back: back, of: length, ahead: progress.ahead, on: progress.course)
    }

    /// The heights of the walk as the hiker walks it. Nil where they aren't known.
    public var profile: ElevationProfile? {
        let (start, isForward, _, total) = begin
        return heights?.walked(from: start, for: total, isForward: isForward, isClosed: progress.course.isClosed)
    }
}
