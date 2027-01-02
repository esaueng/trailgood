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

/// One heart rate out of Apple Health, with what it takes to know whether and with which others it counts.
public struct HeartRecord: Sendable, Hashable {
    public var rate: HeartRate
    /// What Apple Health has it from: a device, or an app. Only to tell one from another.
    public var source: String
    /// The watch has measured it by itself, or with what is connected to it. Not another app on the watch.
    public var isFromWatch: Bool
    /// Somebody typed it in, so nothing has measured it.
    public var isTyped: Bool

    public init(rate: HeartRate, source: String, isFromWatch: Bool, isTyped: Bool) {
        (self.rate, self.source, self.isFromWatch, self.isTyped) = (rate, source, isFromWatch, isTyped)
    }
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
        /// Something, but from no source enough to say anything about the hike.
        case tooFew
        case review(HeartReview)
    }

    /// Of all minutes with a measurement. Each counts the same, and the last one by how much of a minute it is.
    public var average: Double
    /// The highest measurement, and the lowest.
    public var highest: Point
    public var lowest: Double
    /// For a chart. A new line begins where nothing was measured for a while.
    public var lines: [[Point]]
    /// How long the hike was, s, without the breaks.
    public var duration: Double
    /// How much of that has a measurement of the source that all of this is from, s, to the minute.
    public var measured: Double

    /// It has nothing for a good part of the hike, so the average isn't one of all of it.
    public var isPartial: Bool { measured < 0.9 * duration }

    /// An average needs measurements in at least so much of the hike, s, and in this share of it.
    ///
    /// During a workout the watch measures every few seconds. Without one it does so every few minutes at most, and mostly while the arm
    /// is still, so while the hiker rests. A handful of those would give a number that looks as good as a real one and can be far
    /// from it. A quarter of all minutes is more than comes together like that, and 5 minutes keep a short walk from resting on
    /// one or two.
    static let least = (time: 300.0, share: 0.25)
    /// Times added up in another order, or out of parts of a second, can differ by so much, s, and are the same all the same.
    private static let same = 0.001
    /// The chart has at most about so many points, and a line doesn't go on over a gap longer than this, s.
    private static let (most, gap) = (120.0, 300.0)

    /// It is from one source only, whichever has the most minutes of the hike. With as many, the watch goes first: it was worn on this
    /// hike. Apple Health can add up several by itself, but doesn't say how one that measures every second counts beside one that does so
    /// every five. And a chart that changes from one to the other would show steps that no heart has made.
    ///
    /// - Parameter records: In any order. Those from before, after and in the breaks of the hike don't count, nor what was typed in.
    public static func find(in records: [HeartRecord], of recording: HikeRecording) -> Finding {
        guard let end = recording.endedAt, end > recording.startedAt else { return .nothing }
        let (start, breaks, duration) = (recording.startedAt, recording.breaksInside, recording.duration(at: end))
        /// How long the hiker had been hiking by then. Nil when they weren't. A break up to the end has the end in it.
        func time(at: Double) -> Double? {
            guard (start...end).contains(at),
                !breaks.contains(where: { $0.from <= at && (at < $0.to || $0.to == end) })
            else { return nil }
            let rest = breaks.reduce(0) { $1.to <= at ? $0 + $1.to - $1.from : $0 }
            return min(at - start - rest, duration)
        }
        let during = records.compactMap { record in
            record.rate.beats.isFinite && record.rate.beats > 0
                ? time(at: record.rate.at).map { (record, Point(time: $0, beats: record.rate.beats)) } : nil
        }
        guard duration > 0, !during.isEmpty else { return .nothing }
        let sources = Dictionary(grouping: during.filter { !$0.0.isTyped }, by: \.0.source).map { name, all in
            Source(
                name: name, isWatch: all.contains { $0.0.isFromWatch },
                points: all.map(\.1).sorted { $0.time < $1.time },
                duration: duration)
        }
        guard let best = sources.max(by: { $0.goesAfter($1) }), let review = best.review else { return .tooFew }
        return .review(review)
    }

    /// All that one device or app has of a hike.
    private struct Source {
        let name: String
        let isWatch: Bool
        /// In order, and at least one.
        let points: [Point]
        let duration: Double
        let minutes: [Part]
        /// How much of the hike has a measurement, s.
        let measured: Double

        init(name: String, isWatch: Bool, points: [Point], duration: Double) {
            (self.name, self.isWatch, self.points, self.duration) = (name, isWatch, points, duration)
            minutes = HeartReview.parts(of: points, every: 60, in: duration)
            measured = minutes.reduce(0) { $0 + $1.length }
        }

        func goesAfter(_ other: Source) -> Bool {
            if abs(measured - other.measured) > same { return measured < other.measured }
            if isWatch != other.isWatch { return other.isWatch }
            // Any will do, but always the same.
            return (points.count, name) < (other.points.count, other.name)
        }

        /// Nil when there is too little.
        var review: HeartReview? {
            // As above. Else the one that goes first could be too short, and hide another that isn't.
            guard measured + same >= least.time, measured + same >= least.share * duration,
                let highest = points.max(by: { $0.beats < $1.beats }), let lowest = points.map(\.beats).min()
            else { return nil }
            let step = max(60, duration / most)
            var line = (step > 60 ? HeartReview.parts(of: points, every: step, in: duration) : minutes).map(\.point)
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
            // Else a part with many measurements would count more than one with a few.
            return HeartReview(
                average: minutes.reduce(0) { $0 + $1.point.beats * $1.length } / measured, highest: highest,
                lowest: lowest, lines: lines, duration: duration, measured: measured)
        }
    }

    /// The mean of some time of the hike, and how long that is, s.
    private typealias Part = (point: Point, length: Double)

    /// One for each `step` seconds of hiking in which there is any. The breaks are out of it, so one can begin before a break and end after
    /// it. The last one is as long as what is left, and what was measured right at the end belongs to it.
    private static func parts(of points: [Point], every step: Double, in duration: Double) -> [Part] {
        let last = max(0, (duration / step).rounded(.up) - 1)
        return Dictionary(grouping: points) { min(($0.time / step).rounded(.down), last) }.sorted { $0.key < $1.key }
            .map { part, points in
                let count = Double(points.count)
                return (
                    Point(
                        time: points.reduce(0) { $0 + $1.time } / count,
                        beats: points.reduce(0) { $0 + $1.beats } / count), min(step, duration - part * step)
                )
            }
    }
}
