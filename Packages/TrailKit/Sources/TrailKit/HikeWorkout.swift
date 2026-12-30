import Foundation
import WaterKit

/// A finished hike as a workout for a health app: the same start, end, breaks and distance as TrailGood shows. Times are
/// Unix seconds.
public struct HikeWorkout: Sendable, Equatable {
    /// How far the hiker came from one time to another, m.
    public struct Stretch: Sendable, Equatable {
        public var from: Double
        public var to: Double
        public var distance: Double
    }

    public struct Break: Sendable, Equatable {
        public var from: Double
        public var to: Double
    }

    /// Of the recording, so that the same hike is never saved twice.
    public var id: UUID
    public var start: Double
    public var end: Double
    /// In order, inside the hike and apart from each other.
    public var breaks: [Break]
    /// In order, and none in a break as long as the fixes are there. Together they are the distance of the hike.
    public var stretches: [Stretch]
    /// The fixes on the line that TrailGood shows. Empty when there is no line.
    public var route: [GPSFix]

    /// One stretch is at most about this long, s. Apple suggests five minutes: enough to see where it went slowly.
    static let stretchTime = 300.0
}

extension HikeRecording {
    /// Whether this is something to put into Apple Health: finished, and more than a start by accident. One whose clock
    /// went back past its start has no time to give.
    public var isForHealth: Bool {
        guard let endedAt, endedAt > startedAt else { return false }
        return !Self.isTiny(distance: distance ?? 0, duration: duration(at: endedAt))
    }

    /// The breaks of a finished hike, in order, inside the hike and apart from each other, also when the clock was set back.
    var breaksInside: [HikeWorkout.Break] {
        guard let end = endedAt else { return [] }
        var breaks: [HikeWorkout.Break] = []
        for pause in pauses ?? [] {
            let from = max(pause.from, breaks.last?.to ?? startedAt)
            let to = min(pause.to ?? end, end)
            if to > from { breaks.append(.init(from: from, to: to)) }
        }
        return breaks
    }
}

extension HikeStore {
    /// Reads and replays the whole recording, so not for the main thread. Nil when it isn't for Apple Health.
    public func workout(of recording: HikeRecording) throws -> HikeWorkout? {
        guard recording.isForHealth, let end = recording.endedAt else { return nil }
        let (start, breaks) = (recording.startedAt, recording.breaksInside)
        return HikeWorkout(
            id: recording.id, start: start, end: end, breaks: breaks,
            stretches: try stretches(of: recording, from: start, to: end, around: breaks),
            route: try route(of: recording))
    }

    /// The distance of the hike over its time. It adds up to the distance that was saved at the end.
    private func stretches(
        of recording: HikeRecording, from start: Double, to end: Double, around breaks: [HikeWorkout.Break]
    ) throws -> [HikeWorkout.Stretch] {
        guard let total = recording.distance, total > 0 else { return [] }
        let edges = Set(breaks.flatMap { [$0.from, $0.to] })
        var marks = [(time: start, distance: 0.0)]
        /// Always later than the mark before, also when the clock of the phone went back.
        func mark(_ time: Double, _ distance: Double) {
            if time > marks[marks.count - 1].time {
                marks.append((time, distance))
            } else {
                marks[marks.count - 1].distance = distance
            }
        }
        let replayed = replay(try fixes(of: recording), of: recording) { time, tracker in
            guard time < end,
                edges.contains(time) || time - marks[marks.count - 1].time >= HikeWorkout.stretchTime
            else { return }
            mark(time, tracker.distance)
        }
        let whole = replayed.end(at: end).distance
        // Without its fixes nobody knows when the hiker walked how far.
        guard whole > 0 else { return [.init(from: start, to: end, distance: total)] }
        mark(end, whole)
        // A drive takes back what was counted before it was seen to be one.
        for index in marks.indices.dropLast().reversed() {
            marks[index].distance = min(marks[index].distance, marks[index + 1].distance)
        }
        return zip(marks, marks.dropFirst()).compactMap { from, to in
            // A hike from an older version can have been measured a little differently.
            let distance = (to.distance - from.distance) * total / whole
            return distance > 0 ? .init(from: from.time, to: to.time, distance: distance) : nil
        }
    }

    /// Every fix from the first to the last place of each line on the map, so without a drive in between.
    private func route(of recording: HikeRecording) throws -> [GPSFix] {
        let fixes = try track(of: recording)
        var route: [GPSFix] = []
        var next = 0
        for line in try lines(of: recording) {
            var first: Int?
            // The places on a line are those of the fixes, in the same order.
            for place in line {
                guard let index = fixes[next...].firstIndex(where: { $0.coordinate == place }) else { break }
                first = first ?? index
                next = index + 1
            }
            if let first { route += fixes[first..<next] }
        }
        return route
    }
}
