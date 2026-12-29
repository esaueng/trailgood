import Foundation
import WaterKit

/// One of the two devices that can have the same hike.
public enum HikeSide: String, Sendable, Hashable, Codable {
    case phone, watch

    public var other: HikeSide { self == .phone ? .watch : .phone }
}

/// How much of a hike there is: its fixes, and the beginnings and ends of its breaks.
public struct HikePosition: Sendable, Hashable, Codable {
    public var fixes: Int
    public var breaks: Int

    public init(fixes: Int, breaks: Int) { (self.fixes, self.breaks) = (fixes, breaks) }

    static let start = HikePosition(fixes: 0, breaks: 0)
}

extension HikeRecording {
    /// A part of the hike that one device has recorded, without the app being closed in between. Only that device adds to it, and
    /// only at its end. So two copies of a hike are the same for as long as their stretches are.
    public struct Stretch: Sendable, Hashable, Codable {
        public var id: UUID
        public var by: HikeSide
        public var from: HikePosition
    }

    /// How a hike ended.
    public struct Over: Sendable, Hashable, Codable {
        public var at: Double
        public var distance: Double
        public var movingTime: Double?
        /// The hiker didn't want to keep it.
        public var isDropped = false
        /// As `isEndGuessed`.
        public var isGuess: Bool?

        /// Whether it ended in the same way, however that is known.
        func isSame(as other: Over?) -> Bool {
            var mine = self
            mine.isGuess = other?.isGuess
            return mine == other
        }
    }
}

/// A hike without its fixes: enough to tell what another copy of it has that this one hasn't.
public struct HikeOutline: Sendable, Hashable, Codable, Identifiable {
    public var id: UUID
    public var startedAt: Double
    public var stretches: [HikeRecording.Stretch]
    public var fixes: Int
    public var pauses: [HikeRecording.Pause]
    /// Nil while it goes on.
    public var over: HikeRecording.Over?

    public var position: HikePosition { HikePosition(fixes: fixes, breaks: Self.breaks(in: pauses)) }
    public var isOver: Bool { over != nil }
    /// Who records it, or did last.
    public var writer: HikeSide? { stretches.last?.by }
    /// Changes whenever somebody else records, or the same device after a restart.
    public var end: UUID { stretches.last?.id ?? id }

    static func breaks(in pauses: [HikeRecording.Pause]) -> Int { pauses.reduce(0) { $0 + ($1.to == nil ? 1 : 2) } }

    /// How one copy is to another of the same hike.
    public enum Relation: Sendable, Hashable {
        case same
        /// The other one is the same and goes on from here.
        case behind
        case ahead
        /// Both go on after a common beginning. Only one of them can stay.
        case apart
    }

    private func sharedStretches(with other: HikeOutline) -> Int {
        zip(stretches, other.stretches).prefix { $0 == $1 }.count
    }

    /// How far both are the same.
    public func common(with other: HikeOutline) -> HikePosition {
        let shared = sharedStretches(with: other)
        guard shared > 0 else { return .start }
        func end(_ hike: HikeOutline) -> HikePosition {
            shared < hike.stretches.count ? hike.stretches[shared].from : hike.position
        }
        let (here, there) = (end(self), end(other))
        return HikePosition(fixes: min(here.fixes, there.fixes), breaks: min(here.breaks, there.breaks))
    }

    public func relation(to other: HikeOutline) -> Relation {
        let shared = sharedStretches(with: other)
        guard shared > 0 else { return .apart }
        let common = common(with: other)
        /// Nothing in it that the other one hasn't. An end is something too: only who records can set it.
        func hasNothingElse(_ hike: HikeOutline, _ other: HikeOutline) -> Bool {
            shared == hike.stretches.count && hike.position == common
                && (hike.over.map { shared == other.stretches.count && $0.isSame(as: other.over) } ?? true)
        }
        switch (hasNothingElse(self, other), hasNothingElse(other, self)) {
        case (true, true): return .same
        case (true, false): return .behind
        case (false, true): return .ahead
        case (false, false): return .apart
        }
    }

    /// Whether this one just went on where both were last the same, and the other began anew there. Nil when that is the same for
    /// both.
    func wentOn(before other: HikeOutline) -> Bool? {
        let shared = sharedStretches(with: other)
        let (here, there) = (shared == stretches.count, shared == other.stretches.count)
        return here == there ? nil : here
    }

    /// When the hiker last said something on this branch, such as that they pause, after both were the same.
    func lastAct(after common: HikePosition) -> Double? {
        let edges = pauses.flatMap { [$0.from, $0.to].compactMap(\.self) }.dropFirst(common.breaks)
        return (edges + [over?.at].compactMap(\.self)).max()
    }
}

/// A hike with all of its fixes.
public struct HikeCopy: Sendable {
    public var recording: HikeRecording
    /// In the order in which they were recorded.
    public internal(set) var lines: [RawFormat.GPSLine]

    public init(_ recording: HikeRecording, lines: [RawFormat.GPSLine]) {
        (self.recording, self.lines) = (recording, lines)
    }

    public var outline: HikeOutline { recording.outline(fixes: lines.count) }
    public var isOver: Bool { recording.endedAt != nil }

    /// How far the hiker walked after so many fixes, m. The same on both devices, as it doesn't depend on the trail or on when the
    /// app was open.
    public func walked(after fixes: Int) -> Double {
        // Also the way from the last one before.
        Self.walked(lines.dropFirst(max(0, fixes - 1)), pauses: recording.pauses ?? [])
    }

    /// The same after a time.
    public func walked(after time: Double) -> Double {
        let first = lines.firstIndex { $0.ts > time } ?? lines.endIndex
        return walked(after: first)
    }

    private static func walked(_ lines: ArraySlice<RawFormat.GPSLine>, pauses: [HikeRecording.Pause]) -> Double {
        guard lines.count > 1, let first = lines.first else { return 0 }
        return HikeStore.replay(lines.map(\.fix), of: .part(from: first.ts, pauses: pauses)).distance
    }

    /// Where the hike was at that time.
    public func end(at time: Double) -> HikeTracker.End {
        HikeStore.replay(lines.map(\.fix).filter { $0.t <= time }, of: recording).end(at: time)
    }

    /// Whether a copy of the same hike from the other device is the one to keep. Both are over.
    func isReplaced(by other: HikeCopy, from side: HikeSide) -> Bool {
        let common = outline.common(with: other.outline).fixes
        return switch outline.relation(to: other.outline) {
        case .same, .ahead: false
        case .behind: true
        // One that was only ended, without an answer, has nothing of its own. But a real end counts more than a guess.
        case .apart where other.lines.count == common:
            lines.count == common && recording.isEndGuessed == true && other.recording.isEndGuessed != true
        case .apart where lines.count == common: true
        case .apart: HikeBranch.wins(other, over: self, side: side)
        }
    }

    /// It was only guessed here when it ended, and the other device knows that it was then.
    func isConfirmed(by other: HikeCopy) -> Bool {
        recording.isEndGuessed == true && other.recording.isEndGuessed != true
            && outline.relation(to: other.outline) == .same
    }

    /// Both have recorded parts of the same hike, and nobody knows a part better than the device that recorded it. So where the two
    /// aren't the same in what they should share, it is as that one has it.
    func lines(correctedBy other: HikeCopy, from side: HikeSide) -> [RawFormat.GPSLine] {
        let common = outline.common(with: other.outline).fixes
        guard lines.prefix(common) != other.lines.prefix(common) else { return lines }
        var (lines, stretches) = (lines, other.outline.stretches[...])
        while let stretch = stretches.popFirst() {
            let part =
                min(
                    stretch.from.fixes, common)..<max(
                    min(stretch.from.fixes, common), min(stretches.first?.from.fixes ?? common, common))
            if stretch.by == side { lines.replaceSubrange(part, with: other.lines[part]) }
        }
        return lines
    }

    func isTiny(at now: Double) -> Bool {
        let duration = recording.duration(at: now)
        // Without looking at a day's fixes.
        return duration < 600 && HikeRecording.isTiny(distance: walked(after: 0), duration: duration)
    }
}

/// One of two ways on after a common beginning. Which of them is the hike only depends on what was recorded: the one that walked
/// further since, so an iPhone that was left in the car loses. One wins as a whole, so nothing is counted twice.
struct HikeBranch: Sendable, Hashable {
    /// Since the common beginning, m.
    var walked: Double
    /// When the hiker last said something here, such as that they pause.
    var lastAct: Double?
    /// This one just went on, and the other one began anew. Nil when that is the same for both.
    var wentOn: Bool?
    var side: HikeSide

    /// Two devices on the same hiker don't measure the same. A smaller difference, m, says nothing.
    static let clear = 50.0
    /// Whoever has walked further than this, m, after the hike was ended on the other device, still hikes.
    static let hikesOn = 100.0

    func wins(over other: HikeBranch) -> Bool {
        if abs(walked - other.walked) >= Self.clear { return walked > other.walked }
        if lastAct != other.lastAct { return lastAct ?? 0 > other.lastAct ?? 0 }
        return wentOn ?? (side == .phone)
    }

    /// - Parameter walked: How far each went since, if it is known already.
    init(_ hike: HikeOutline, and other: HikeOutline, walked: Double, side: HikeSide) {
        self.walked = walked
        (lastAct, wentOn) = (hike.lastAct(after: hike.common(with: other)), hike.wentOn(before: other))
        self.side = side
    }

    /// Whether `hike` stays, and not `other`.
    static func wins(_ hike: HikeCopy, over other: HikeCopy, side: HikeSide) -> Bool {
        let (mine, theirs) = (hike.outline, other.outline)
        let common = mine.common(with: theirs).fixes
        return HikeBranch(mine, and: theirs, walked: hike.walked(after: common), side: side).wins(
            over: HikeBranch(theirs, and: mine, walked: other.walked(after: common), side: side.other))
    }
}
