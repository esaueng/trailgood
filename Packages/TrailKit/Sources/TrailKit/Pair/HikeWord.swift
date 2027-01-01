import Foundation
import WaterKit

/// What one device says to the other about the hike. Each word has all of the state in it, so it doesn't matter when one gets
/// lost, comes twice or comes late: the next one says it again.
public struct HikeWord: Sendable, Codable {
    /// What the hiker did on the device that doesn't record.
    public struct Order: Sendable, Hashable, Codable {
        public enum Kind: String, Sendable, Codable { case pause, goOn, end, drop }

        var id = UUID()
        /// It counts for this one only. The other device can have begun the next one meanwhile.
        var hike: UUID
        public var kind: Kind
        /// When, Unix seconds.
        public var at: Double
    }

    /// Whether the hiker wants to be led back. The last one that was said counts.
    public struct Way: Sendable, Hashable, Codable {
        public var wantsWayBack: Bool
        /// Back at the start, but the hike isn't over.
        public var walksOn: Bool
        public var at: Double

        public init(wantsWayBack: Bool, walksOn: Bool, at: Double) {
            (self.wantsWayBack, self.walksOn, self.at) = (wantsWayBack, walksOn, at)
        }
    }

    /// How it is with the device that records.
    public struct Live: Sendable, Hashable, Codable {
        /// Until when there is no other fix than those that are known, Unix seconds.
        public var asOf: Double
        public var isStill = false
        /// It isn't allowed to know where it is.
        public var isBlind = false
        /// Such as on a full device.
        public var isNotSaving = false

        public init(asOf: Double, isStill: Bool = false, isBlind: Bool = false, isNotSaving: Bool = false) {
            (self.asOf, self.isStill, self.isBlind, self.isNotSaving) = (asOf, isStill, isBlind, isNotSaving)
        }
    }

    /// A warning or a turn that the hiker has got. From the iPhone also a warning that it is about to give.
    public struct Told: Sendable, Hashable, Codable {
        /// `turn` for one of those, and else what it is about.
        public var what: String
        public var at: Double

        public init(what: String, at: Double) { (self.what, self.at) = (what, at) }

        public static let turn = "turn"
        public var isTurn: Bool { what == Self.turn }
    }

    struct Subject: Sendable, Hashable, Codable {
        var outline: HikeOutline
        var name: String
        /// The hiker was asked whether it is over, as the other device says, and goes on.
        var isKept = false
        /// So little that it was most likely started by accident.
        var isTiny = false
    }

    /// How much is here of the hike as the other device has it.
    struct Have: Sendable, Hashable, Codable {
        /// The `end` of the other one's outline.
        var end: UUID
        var fixes: Int
    }

    struct Fixes: Sendable, Codable {
        var end: UUID
        var from: Int
        /// As in the file of a hike.
        var gps: Data
    }

    struct Want: Sendable, Hashable, Codable {
        var hash: String
        var from: Int
    }

    struct Piece: Sendable, Codable {
        var hash: String
        var from: Int
        var data: Data
    }

    struct Heard: Sendable, Hashable, Codable {
        var run: UUID
        var state: Int
    }

    /// How far the hiker went here since both were the same.
    struct Walked: Sendable, Hashable, Codable {
        /// The `end` of the other one's outline that this is in comparison to.
        var against: UUID
        var distance: Double
    }

    var version = 1
    var from: HikeSide
    /// Since the app was opened.
    var run: UUID
    var number = 0
    var sentAt = 0.0
    /// Rises with everything that the other one has to know soon.
    var state = 0
    var heard: Heard?
    var asks = false
    var hike: Subject?
    /// The last hike that the hiker didn't want to keep.
    var dropped: HikeOutline?
    var have: Have?
    var fixes: Fixes?
    var offers: [HikePaper.Tag] = []
    var wants: Want?
    var piece: Piece?
    var order: Order?
    var took: UUID?
    var way: Way?
    var walked: Walked?
    /// The branch, by its `end`, that isn't the hike.
    var beats: UUID?
    var isWatched = false
    var hasWorkout = false
    var live: Live?
    var told: [Told] = []
    /// What the watch has just measured. Only while somebody looks at the hike on the iPhone, which shows it and keeps it nowhere. An
    /// older app takes no notice, and one that says nothing of it is one without any.
    var heart: HeartRate?
    /// The edition of the `LaterClosures` that this side has for the hike, or 0 without any. An older app says nothing of it, and isn't
    /// sent any.
    var knows: Int?
    /// Those aren't all that the edition lists: see `LaterClosures.isPart`. Nil when they are.
    var knowsPart: Bool?
    /// `LaterClosures`, packed, for a side that has none, those of an older edition or only a part. An older app takes no notice.
    var closures: Data?

    public func encoded() throws -> Data {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        return try encoder.encode(self)
    }

    public init(encoded data: Data) throws { self = try PropertyListDecoder().decode(HikeWord.self, from: data) }

    init(from side: HikeSide, run: UUID) { (from, self.run) = (side, run) }

    static func pack(_ lines: some Sequence<RawFormat.GPSLine>) throws -> Data {
        let encoder = JSONEncoder()
        var text = Data()
        for line in lines {
            text.append(try encoder.encode(line))
            text.append(0x0A)
        }
        return try Gzip.compress(text)
    }

    /// Nil when one of them can't be read: what comes after it would be in the wrong place.
    static func unpack(_ data: Data) -> [RawFormat.GPSLine]? {
        guard let text = try? Gzip.decompressAvailable(data).data else { return nil }
        return try? text.split(separator: 0x0A).map {
            try JSONDecoder().decode(RawFormat.GPSLine.self, from: Data($0))
        }
    }
}
