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

/// Which finished hikes to send now. Each is sent again until the phone has said that it has it: a file can get lost or
/// stuck on the way, and so can the answer.
public enum HikeOutbox {
    /// Nothing is done about a file that was sent less long ago than this, s.
    static let patience = 3600.0

    public struct Plan: Sendable, Equatable {
        public var send: Set<UUID> = []
        /// Files that got stuck, to take back first.
        public var cancel: Set<UUID> = []
    }

    /// - Parameters:
    ///   - kept: The finished hikes on the watch.
    ///   - onTheWay: Those whose file the system still holds.
    ///   - sentAt: When each was last sent, Unix seconds.
    public static func plan(kept: Set<UUID>, onTheWay: Set<UUID>, sentAt: [UUID: Double], now: Double) -> Plan {
        var plan = Plan()
        for id in kept {
            // A clock that was set back must not hold it up either.
            if let sent = sentAt[id], abs(now - sent) < patience { continue }
            plan.send.insert(id)
            if onTheWay.contains(id) { plan.cancel.insert(id) }
        }
        return plan
    }
}
