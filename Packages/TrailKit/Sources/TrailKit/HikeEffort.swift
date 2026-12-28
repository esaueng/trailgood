import Foundation
import WaterKit

/// What one finished hike says about how fast the hiker is, in a few numbers. It has no place and no time of day in it.
public struct HikeEffort: Sendable, Hashable, Codable, Identifiable {
    /// A part of the hike: all that went up, all that went down, or all that was level.
    struct Part: Sendable, Hashable, Codable {
        /// m
        var distance = 0.0
        var climb = Climb(up: 0, down: 0)
        /// On the move, s.
        var time = 0.0
    }

    public let id: HikeRecording.ID
    /// Which day it was where the hiker is, counted from 1970.
    let day: Int
    /// Up, down and level when the heights are known, else one. None when there was no walk to learn from.
    var parts: [Part]
    let hasHeights: Bool
    /// How long the hiker stood or sat, s.
    let breaks: Double

    /// m
    public var distance: Double { parts.reduce(0) { $0 + $1.distance } }
    /// On the move, s.
    public var time: Double { parts.reduce(0) { $0 + $1.time } }

    /// Less than this, m and s, says little about a walk.
    static let least = (distance: 800.0, time: 600.0)
    /// Slower or faster on average is not somebody hiking, m/s: about 0.8 and 5.6 miles an hour.
    static let hiking = 0.35...2.5

    /// About the years 1833 to 2106. Another day comes from a damaged file.
    private static let days = -50_000...50_000
    /// More than this, m or s, is no hike either.
    private static let most = 1e7

    var isWorthLearningFrom: Bool {
        isPossible && distance >= Self.least.distance && time >= Self.least.time
            && Self.hiking.contains(distance / time)
    }

    /// Damaged files and fixes can hold any number, also ones that can't be reckoned with or saved.
    var isPossible: Bool {
        Self.days.contains(day) && (0...Self.most).contains(breaks)
            && parts.allSatisfy { part in
                // Nobody climbs further than they walk.
                [part.distance, part.time, part.climb.up, part.climb.down].allSatisfy { (0...Self.most).contains($0) }
                    && max(part.climb.up, part.climb.down) <= part.distance
            }
    }

    /// Nil when there is no such day.
    static func day(of time: Double, in zone: TimeZone = .current) -> Int? {
        let shift = zone.secondsFromGMT(for: Date(timeIntervalSince1970: time))
        let day = ((time + Double(shift)) / 86400).rounded(.down)
        return (Double(days.lowerBound)...Double(days.upperBound)).contains(day) ? Int(day) : nil
    }

    /// "2026-12-27".
    static func date(ofDay day: Int) -> String {
        Date(timeIntervalSince1970: Double(day) * 86400).formatted(.iso8601.year().month().day())
    }
}

extension HikeStore {
    /// Reads and replays the whole recording, so not for the main thread.
    public func effort(of recording: HikeRecording) throws -> HikeEffort {
        effort(of: recording, try fixes(of: recording))
    }

    func effort(of recording: HikeRecording, _ fixes: [GPSFix]) -> HikeEffort {
        var steps = EffortSteps()
        let tracker = replay(fixes, of: recording) { steps.note($0, $1) }
        // A drive home is no part of it, nor what was counted before it was seen to be one.
        let end = tracker.end(at: recording.endedAt ?? .infinity)
        return steps.effort(of: recording, until: end.distance)
    }
}

/// The hike as it went on, to sum it up.
private struct EffortSteps {
    private struct Step {
        /// So far, m and s.
        var distance: Double
        var moving: Double
        /// Standing before it, s.
        var rest: Double
        /// Above the sea, m, and how many fixes that is the mean of.
        var height = 0.0
        var heights = 0
    }

    /// The heights along this much of the way are taken together, m: single ones jump about.
    private static let stretch = 150.0
    private static let around = 40.0
    /// Less exact heights are left out, m.
    private static let heightAccuracy = 15.0
    /// Steeper than this counts as up or down.
    private static let steep = 0.03
    /// Longer than this is no break of a hike but something else, such as a night, s.
    private static let longestBreak = 3600.0
    /// Moved further than this with nothing counted, m, the hiker didn't rest.
    private static let unseen = 200.0

    private var steps = [Step(distance: 0, moving: 0, rest: 0)]
    private var last: GPSFix?
    private var hasDriven = false

    mutating func note(_ time: Double, _ tracker: HikeTracker) {
        guard let fix = tracker.lastFix else { return }
        if tracker.isDriving { hasDriven = true }
        while steps.count > 1, let step = steps.last, step.distance > tracker.distance { steps.removeLast() }
        if let step = steps.last, tracker.distance > step.distance {
            let idle = last.map { time - $0.t - (tracker.movingTime - step.moving) } ?? 0
            let away = last.map { $0.coordinate.distance(to: fix.coordinate) - (tracker.distance - step.distance) } ?? 0
            let isRest = !hasDriven && away < Self.unseen
            steps.append(
                Step(
                    distance: tracker.distance, moving: tracker.movingTime,
                    rest: isRest ? min(max(idle, 0), Self.longestBreak) : 0))
            (last, hasDriven) = (fix, false)
        }
        // Until the first move nobody hikes: they put on their boots.
        guard let height = fix.altitude, fix.verticalAccuracy ?? .infinity <= Self.heightAccuracy, fix.t == time else {
            return
        }
        steps[steps.count - 1].height += height
        steps[steps.count - 1].heights += 1
    }

    func effort(of recording: HikeRecording, until end: Double) -> HikeEffort {
        let steps = steps.filter { $0.distance <= end }
        // Each stretch from one of these to the next.
        var marks = [0]
        for i in steps.indices where steps[i].distance - steps[marks[marks.count - 1]].distance >= Self.stretch {
            marks.append(i)
        }
        // The last one goes on to the end.
        if marks.count > 1 { marks[marks.count - 1] = steps.count - 1 }
        let heights = marks.map { height(at: $0, of: steps) }
        let known = heights.reduce(0) { $0 + ($1 == nil ? 0 : 1) }
        let hasHeights = marks.count > 1 && Double(known) >= 0.8 * Double(marks.count)

        var (up, down, level) = (HikeEffort.Part(), HikeEffort.Part(), HikeEffort.Part())
        for (i, (from, to)) in zip(marks, marks.dropFirst()).enumerated() {
            let distance = steps[to].distance - steps[from].distance
            let time = steps[to].moving - steps[from].moving
            // Neither a walk nor a hill.
            guard time > 0, distance / time <= 3 else { continue }
            func add(to part: inout HikeEffort.Part, _ rise: Double) {
                part.distance += distance
                part.time += time
                part.climb = part.climb + Climb(up: max(rise, 0), down: max(-rise, 0))
            }
            guard hasHeights else {
                add(to: &level, 0)
                continue
            }
            guard let a = heights[i], let b = heights[i + 1] else { continue }
            switch (b - a) / distance {
            case Self.steep...: add(to: &up, b - a)
            case ...(-Self.steep): add(to: &down, b - a)
            default: add(to: &level, b - a)
            }
        }
        let parts = [up, down, level].filter { $0.distance > 0 }.map {
            // To the metre and the second is more than it is worth.
            HikeEffort.Part(
                distance: $0.distance.rounded(),
                climb: Climb(up: $0.climb.up.rounded(), down: $0.climb.down.rounded()), time: $0.time.rounded())
        }
        let nothing = HikeEffort(id: recording.id, day: 0, parts: [], hasHeights: false, breaks: 0)
        guard let day = HikeEffort.day(of: recording.startedAt) else { return nothing }
        let effort = HikeEffort(
            id: recording.id, day: day, parts: parts, hasHeights: hasHeights,
            breaks: steps.reduce(0) { $0 + $1.rest }.rounded())
        return effort.isPossible ? effort : nothing
    }

    private func height(at index: Int, of steps: [Step]) -> Double? {
        let here = steps[index].distance
        var (sum, count) = (0.0, 0)
        for step in steps[...index].reversed() {
            if here - step.distance > Self.around { break }
            (sum, count) = (sum + step.height, count + step.heights)
        }
        for step in steps[(index + 1)...] {
            if step.distance - here > Self.around { break }
            (sum, count) = (sum + step.height, count + step.heights)
        }
        return count > 0 ? sum / Double(count) : nil
    }
}
