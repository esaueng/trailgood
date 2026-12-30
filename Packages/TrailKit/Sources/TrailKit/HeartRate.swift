import Foundation

/// One measurement of the heart rate. TrailGood only shows it: Apple Health keeps them, and no hike, file or setting ever has one.
/// It can be coded for the one way it goes, from the watch straight to the iPhone in a `HikeWord`.
public struct HeartRate: Sendable, Hashable, Codable {
    /// In a minute.
    public var beats: Double
    /// When it was measured, Unix seconds.
    public var at: Double

    public init(beats: Double, at: Double) { (self.beats, self.at) = (beats, at) }

    /// After this long, s, it says nothing about now any more.
    public static let lasts = 60.0

    /// Whether it can be shown as the heart rate now. Neither can one from the future, as after a clock was set back.
    public func isCurrent(at now: Double) -> Bool { abs(now - at) <= Self.lasts }
}

/// The heart rate during a finished hike, without its breaks. It is made anew each time it is shown, and never saved.
public struct HeartReview: Sendable, Hashable {
    public struct Point: Sendable, Hashable {
        /// How long the hiker had been hiking, s, without the breaks.
        public var time: Double
        public var beats: Double
    }

    /// What there is for a hike.
    public enum Finding: Sendable, Hashable {
        case nothing
        /// Something, but not enough to say anything about the hike.
        case tooFew
        case review(HeartReview)
    }

    /// Of all minutes with a measurement, each of which counts the same.
    public var average: Double
    /// The highest measurement, and the lowest.
    public var highest: Point
    public var lowest: Double
    /// For a chart. A new line begins where nothing was measured for a while.
    public var lines: [[Point]]
    /// How long the hike was, s, without the breaks.
    public var duration: Double
    /// How much of that has a measurement, s, to the minute.
    public var measured: Double

    /// Nothing was measured for a good part of the hike, so the average isn't one of all of it.
    public var isPartial: Bool { measured < 0.9 * duration }

    /// An average needs measurements in at least so many different minutes, and in this share of the hike.
    ///
    /// During a workout the watch measures every few seconds. Without one it does so every few minutes at most, and mostly while the arm
    /// is still, so while the hiker rests. A handful of those would give a number that looks as good as a real one and can be far
    /// from it. A quarter of all minutes is more than comes together like that, and 5 minutes keep a short walk from resting on
    /// one or two.
    static let least = (minutes: 5, share: 0.25)
    /// The chart has at most about so many points, and a line doesn't go on over a gap longer than this, s.
    private static let (most, gap) = (120.0, 300.0)

    /// - Parameter rates: In any order. Those from before, after and in the breaks of the hike don't count.
    public static func find(in rates: [HeartRate], of recording: HikeRecording) -> Finding {
        guard let end = recording.endedAt, end > recording.startedAt else { return .nothing }
        let (start, breaks) = (recording.startedAt, recording.breaksInside)
        let points: [Point] = rates.compactMap { rate in
            guard rate.beats.isFinite, rate.beats > 0, (start...end).contains(rate.at),
                !breaks.contains(where: { $0.from <= rate.at && rate.at < $0.to })
            else { return nil }
            let rest = breaks.reduce(0) { $1.to <= rate.at ? $0 + $1.to - $1.from : $0 }
            return Point(time: rate.at - start - rest, beats: rate.beats)
        }.sorted { $0.time < $1.time }
        guard let highest = points.max(by: { $0.beats < $1.beats }), let lowest = points.map(\.beats).min() else {
            return .nothing
        }
        let duration = recording.duration(at: end)
        // Else a part with many measurements would count more than one with a few.
        let minutes = mean(of: points, every: 60)
        let measured = min(Double(minutes.count) * 60, duration)
        guard minutes.count >= least.minutes, measured >= least.share * duration else { return .tooFew }

        let step = max(60, duration / most)
        var line = step > 60 ? mean(of: points, every: step) : minutes
        // It belongs on the line, as it is one of the two numbers over it.
        if !line.contains(highest) {
            line.insert(highest, at: line.firstIndex { $0.time > highest.time } ?? line.count)
        }
        var lines: [[Point]] = []
        for point in line {
            if let last = lines.last?.last, point.time - last.time <= max(gap, 2 * step) {
                lines[lines.count - 1].append(point)
            } else {
                lines.append([point])
            }
        }
        return .review(
            HeartReview(
                average: minutes.reduce(0) { $0 + $1.beats } / Double(minutes.count), highest: highest, lowest: lowest,
                lines: lines, duration: duration, measured: measured))
    }

    /// One for each `step` seconds in which there is any.
    private static func mean(of points: [Point], every step: Double) -> [Point] {
        Dictionary(grouping: points) { Int($0.time / step) }.sorted { $0.key < $1.key }.map { _, points in
            let count = Double(points.count)
            return Point(
                time: points.reduce(0) { $0 + $1.time } / count, beats: points.reduce(0) { $0 + $1.beats } / count)
        }
    }
}
