import Foundation

/// A finished hike on its way from the watch to the phone, in one file.
public struct HikeParcel: Sendable, Hashable, Codable {
    public var recording: HikeRecording
    /// The fixes, as they were recorded.
    var gps: Data

    public init(contentsOf file: URL) throws {
        self = try PropertyListDecoder().decode(HikeParcel.self, from: Data(contentsOf: file))
    }

    init(recording: HikeRecording, gps: Data) { (self.recording, self.gps) = (recording, gps) }

    public func write(to file: URL) throws {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        try encoder.encode(self).write(to: file, options: .atomic)
    }
}

/// Which finished hikes to send now, and when to look again. Each is sent again until the phone has said that it has it: a
/// file can get lost or stuck on the way, and so can the answer.
public enum HikeOutbox {
    /// Nothing is done about a file that was sent less long ago than this, s.
    static let patience = 3600.0
    /// How long after a file couldn't be sent to send the next, s, by how often that has happened. The first time right
    /// away, as the system then waits for the phone by itself.
    static let waits = [0, 60, 300, 3600.0]
    /// With the phone near, no longer than this, s.
    private static let waitNear = 60.0
    /// How long after a hike its workout can still come, s. Health can take its time, or never answer.
    static let workoutTime = 3600.0

    /// The last time a hike was sent.
    public struct Sent: Sendable, Equatable, Codable {
        /// When, or when it failed, Unix seconds.
        var at: Double
        /// The name of its file, as an earlier one can still fail after it.
        var file: String
        /// How often in a row.
        var failures = 0
        var hasFailed = false

        /// - Parameter before: The time before that, if there was one.
        public init(_ file: String, at: Double, after before: Sent?) {
            (self.at, self.file, failures) = (at, file, before?.failures ?? 0)
        }

        public mutating func fail(_ file: String, at now: Double) {
            guard file == self.file, !hasFailed else { return }
            (at, hasFailed, failures) = (now, true, failures + 1)
        }

        func wait(isNear: Bool) -> Double {
            guard hasFailed else { return patience }
            let wait = waits[min(failures, waits.count) - 1]
            return isNear ? min(wait, waitNear) : wait
        }
    }

    public struct Plan: Sendable, Equatable {
        public var send: Set<UUID> = []
        /// Files that got stuck, to take back first.
        public var cancel: Set<UUID> = []
        /// When to look again if nothing happens until then, Unix seconds. Nil when nothing waits, or the system still has
        /// the files: it sends those without the app.
        public var next: Double?
    }

    /// Until when a hike waits for its workout in Health, so that the phone learns of both together, Unix seconds. Nil when
    /// it has one, or it has taken too long.
    public static func waitsForWorkout(_ recording: HikeRecording, now: Double) -> Double? {
        guard recording.healthWorkout == nil, let end = recording.endedAt else { return nil }
        // A clock that was set back must not hold it up either.
        return abs(now - end) < workoutTime ? end + workoutTime : nil
    }

    /// Whether the phone's answer is about the hike as it is here, so that it may be deleted. The workout can have come after
    /// it was sent.
    /// - Parameters:
    ///   - workout: The one that came with the hike the phone has saved.
    ///   - end: When that was over. Nil when an older app doesn't say.
    public static func isDone(_ recording: HikeRecording, saved workout: UUID?, endedAt end: Double? = nil) -> Bool {
        recording.endedAt != nil && recording.healthWorkout == workout && end ?? recording.endedAt == recording.endedAt
    }

    /// - Parameters:
    ///   - kept: The finished hikes on the watch.
    ///   - held: Those that wait for their workout, and until when.
    ///   - onTheWay: Those whose file the system still holds.
    ///   - sent: What came of sending each.
    ///   - isNear: The phone can be reached now.
    public static func plan(
        kept: Set<UUID>, held: [UUID: Double] = [:], onTheWay: Set<UUID>, sent: [UUID: Sent], isNear: Bool = false,
        now: Double
    ) -> Plan {
        var plan = Plan()
        func lookAgain(_ time: Double) { plan.next = min(plan.next ?? time, time) }
        for id in kept {
            if let until = held[id] {
                lookAgain(until)
                continue
            }
            if let sent = sent[id] {
                let wait = sent.wait(isNear: isNear)
                // A clock that was set back must not hold it up either.
                if abs(now - sent.at) < wait {
                    if !onTheWay.contains(id) { lookAgain(sent.at + wait) }
                    continue
                }
            }
            plan.send.insert(id)
            if onTheWay.contains(id) { plan.cancel.insert(id) }
        }
        return plan
    }
}
