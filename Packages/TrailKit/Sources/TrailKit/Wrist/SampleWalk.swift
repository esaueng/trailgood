import Foundation
import WaterKit

/// A made-up walk on a made-up loop, to show the hike screens of the watch before anybody has hiked. What is said about it comes
/// from the same tracker as on a real hike. Nobody's place is in it, and it is no trail that there is.
public struct SampleWalk: Sendable {
    public let hike: Hike
    public private(set) var tracker: HikeTracker
    /// Which way the hiker faces, degrees true.
    public private(set) var facing = 0.0
    /// The heights of all of it, as the hiker walks it.
    public let profile: ElevationProfile

    private let loop: TrailGraph.Edge
    /// How far along the hiker is, m, and since when they walk, s.
    private var gone = 0.0
    private var time = 0.0

    /// So far along it is when it is first seen, and so far it goes before it begins there again.
    private static let first = 0.38
    private static let last = 0.86
    /// m for each second: as people walk.
    private static let speed = 1.25

    /// Nil only if the tracker ever took it for something else than a walk to follow. A test sees to it that it doesn't.
    public init?() {
        let hike = Self.loopHike
        guard let course = hike.course, let profile = hike.elevation(along: course) else { return nil }
        (self.hike, self.profile, loop) = (hike, profile, course.path)
        tracker = HikeTracker(graph: TrailGraph(hike: hike), startedAt: 0, course: course.with(profile))
        // As far apart as the tracker still sees each bend.
        while gone < Self.first * loop.length { walk(10) }
        guard case .on = tracker.onRoute else { return nil }
    }

    /// Whether it has to begin again, with a copy of what it was at first.
    public var isOver: Bool { gone >= Self.last * loop.length }

    /// The hiker walks on.
    /// - Parameter distance: m
    public mutating func walk(_ distance: Double) {
        gone += distance
        time += distance / Self.speed
        let place = loop.point(at: gone)
        facing = loop.point(at: gone - 12).bearing(to: loop.point(at: gone + 12))
        _ = tracker.ingest(
            GPSFix(
                t: time, latitude: place.latitude, longitude: place.longitude, horizontalAccuracy: 5,
                speed: Self.speed, course: facing))
    }

    public var guidance: Guidance {
        Guidance(tracker, on: hike, facing: facing, wantsWayBack: false, walksOn: false)
    }

    public var estimate: Estimate? { guidance.forecast.map { Estimate($0, at: time) } }

    /// The walk with the hiker on it.
    public var line: WalkLine {
        guard case .on(let place) = tracker.onRoute, place.total > 0 else { return WalkLine() }
        return WalkLine(here: 1 - place.left / place.total)
    }

    // MARK: The loop

    /// Some two miles, with a few bends and two hills.
    private static let loopHike: Hike = {
        let count = 240
        let line = (0...count).map { i in
            let turn = Double(i % count) / Double(count) * 2 * .pi
            let away = 0.0042 * (1 + 0.24 * sin(2 * turn + 0.5) + 0.1 * sin(3 * turn) + 0.035 * sin(9 * turn + 1))
            // A degree of longitude is shorter than one of latitude.
            return Coordinate(
                latitude: 44.9 + away * cos(turn), longitude: -86 + away * sin(turn) / cos(44.9 * .pi / 180))
        }
        let heights = (0...count).map { i in
            let along = Double(i % count) / Double(count) * 2 * .pi
            return 200 + 9 * sin(2 * along - 1.2) + 6 * sin(3 * along + 0.4) + 1.5 * sin(8 * along)
        }
        let miles = TrailGraph.Edge(line).length / 1609.344
        var hike = Hike(
            id: "sample", name: "", place: "", shape: .loop, trailMiles: miles, walkMiles: miles, climbFeet: 100,
            access: Hike.Access(status: .noClosureListed, closedMiles: 0, notes: [], season: []), parking: [],
            sources: [], confidence: .unverified, issues: [], lines: [line])
        hike.heights = TrailHeights(lines: [line], text: encode(heights))
        return hike
    }()

    /// As `TrailHeights` reads them: the first one, and then the steps from each to the next, in half metres.
    private static func encode(_ heights: [Double]) -> String {
        var (text, last) = ("", 0)
        for height in heights {
            let next = Int((height * 2).rounded())
            var value = (next - last) << 1
            if next < last { value = ~value }
            last = next
            while value >= 0x20 {
                text.unicodeScalars.append(UnicodeScalar(UInt8((0x20 | (value & 0x1F)) + 63)))
                value >>= 5
            }
            text.unicodeScalars.append(UnicodeScalar(UInt8(value + 63)))
        }
        return text
    }
}
