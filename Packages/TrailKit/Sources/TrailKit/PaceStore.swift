import Foundation
import Synchronization

/// What the app has learned about how fast the hiker is, and what they have set themselves: one small file on the device.
///
/// It keeps a few numbers for each hike and works out the pace from those, so that is quick however many there are. A hike
/// that is deleted takes its numbers with it. Of one that was forgotten before, only the date stays.
public struct PaceStore: Sendable {
    /// All that is saved. What can't be read is made again from the hikes, but for what the hiker has set.
    struct Saved: Sendable, Equatable, Codable {
        /// Of the way the numbers of a hike are found. With another they are all found again.
        static let version = 1

        var version = Saved.version
        var efforts: [HikeEffort] = []
        /// Hikes that are recorded twice, on the watch and the iPhone, and count only once.
        var twins: Set<HikeRecording.ID> = []
        /// The hiker wanted these forgotten, though the hikes are kept.
        var forgotten: Set<HikeRecording.ID> = []
        /// On which days those were, for when they are deleted.
        var daysOfForgotten: [HikeRecording.ID: Set<Int>] = [:]
        /// The same of those that are deleted, and nothing else of them: the watch can still bring its copy of one.
        var forgottenDays: Set<Int> = []
        /// On level ground, s for each metre.
        var byHand: Double?

        init() {}

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            byHand = try? values.decodeIfPresent(Double.self, forKey: .byHand)
            forgotten = (try? values.decodeIfPresent(Set<HikeRecording.ID>.self, forKey: .forgotten)) ?? []
            daysOfForgotten =
                (try? values.decodeIfPresent([HikeRecording.ID: Set<Int>].self, forKey: .daysOfForgotten)) ?? [:]
            forgottenDays = (try? values.decodeIfPresent(Set<Int>.self, forKey: .forgottenDays)) ?? []
            guard (try? values.decode(Int.self, forKey: .version)) == Self.version,
                let efforts = try? values.decode([HikeEffort].self, forKey: .efforts)
            else { return }
            self.efforts = efforts
            twins = (try? values.decodeIfPresent(Set<HikeRecording.ID>.self, forKey: .twins)) ?? []
        }

        var learned: PersonalPace { PaceLearner.learn(from: efforts.filter { !twins.contains($0.id) }) }
        var pace: PersonalPace { byHand.map(learned.set(byHand:)) ?? learned }
    }

    /// Reading the file and writing it back changed is one step: a hike can come from the watch while another is read.
    private static let changes = Mutex(())
    private let file: URL
    var disk = Disk()

    /// - Parameter folder: Where the file is, apart from the hikes.
    public init(folder: URL) { file = folder.appending(path: "pace.json") }

    /// The pace to start a hike with: the one set by hand, or else what was learned, or the rule when that is nothing.
    public var pace: PersonalPace { saved.pace }
    /// What was learned, also while another one is set by hand.
    public var learned: PersonalPace { saved.learned }
    /// On level ground, s for each metre. Nil when it is automatic.
    public var setByHand: Double? { saved.byHand }
    /// What is known of each hike, the newest first, to show it.
    public var efforts: [HikeEffort] {
        saved.efforts.sorted { ($0.day, $0.id.uuidString) > ($1.day, $1.id.uuidString) }
    }

    var saved: Saved {
        (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(Saved.self, from: $0) } ?? Saved()
    }

    private func change(_ change: (inout Saved) -> Void) throws {
        try Self.changes.withLock { _ in
            let before = saved
            var after = before
            change(&after)
            guard after != before else { return }
            try disk.makeFolder(file.deletingLastPathComponent())
            try disk.write(JSONEncoder().encode(after), to: file)
        }
    }

    /// - Parameter pace: On level ground, s for each metre, within `PersonalPace.settable`. Nil is automatic again.
    public func set(byHand pace: Double?) throws {
        let range = PersonalPace.settable
        // Not a number at all: nothing was set.
        if let pace, !pace.isFinite { return }
        try change { $0.byHand = pace.map { min(max($0, range.lowerBound), range.upperBound) } }
    }

    /// Learns from finished hikes that are new, and forgets those that were deleted. Call it whenever the hikes have
    /// changed. The first time it reads all of them, so not on the main thread.
    public func update(from hikes: HikeStore) throws {
        let all = finished(in: hikes)
        try change { saved in
            for (id, days) in saved.daysOfForgotten where !hikes.hasFolder(id) {
                saved.forgottenDays.formUnion(days)
                saved.daysOfForgotten[id] = nil
            }
            saved.forgotten = saved.forgotten.filter(hikes.hasFolder)
            // Only once, when a hike is new: one that is learned from was no copy then, and doesn't become one.
            let known = Set(saved.efforts.map(\.id)).union(saved.forgotten)
            let forgotten = all.filter { saved.forgotten.contains($0.id) }
            // Nothing better than its day is known of one that is deleted, or has no end.
            let days = forgotten.filter { Self.span(of: $0) == nil }.map(Self.days).reduce(saved.forgottenDays) {
                $0.union($1)
            }
            for hike in all where !known.contains(hike.id) {
                guard
                    forgotten.contains(where: { Self.isSame(hike, $0) }) || !days.isDisjoint(with: Self.days(of: hike))
                else { continue }
                saved.forgotten.insert(hike.id)
            }
        }
        let known = saved
        for hike in all
        where !known.forgotten.contains(hike.id) && !known.efforts.contains(where: { $0.id == hike.id }) {
            if Task.isCancelled { break }
            // One that can't be read now is tried again the next time.
            guard let effort = try? hikes.effort(of: hike) else { continue }
            try change { saved in
                // Forgotten, or read by somebody else, meanwhile.
                guard !saved.forgotten.contains(hike.id), !saved.efforts.contains(where: { $0.id == hike.id }) else {
                    return
                }
                saved.efforts.append(effort)
            }
        }
        // Read again, as one can have been deleted meanwhile. One that can't be read now isn't deleted.
        let left = finished(in: hikes)
        try change { saved in
            saved.efforts.removeAll { !hikes.hasFolder($0.id) }
            // One that teaches nothing, such as without its fixes, must not hide the other.
            let useful = Set(saved.efforts.filter(\.isWorthLearningFrom).map(\.id))
            saved.twins = Self.twins(among: left.filter { useful.contains($0.id) })
        }
    }

    /// Forgets all that was learned, for good: the hikes are kept, but nothing is learned from them again. What was set by
    /// hand stays.
    public func forget(_ hikes: HikeStore) throws {
        let all = finished(in: hikes)
        try change { saved in
            // Of one that was deleted just now, only the day where the hiker was is known.
            for effort in saved.efforts where effort.isPossible {
                saved.daysOfForgotten[effort.id] = [effort.day - 1, effort.day, effort.day + 1]
            }
            for hike in all { saved.daysOfForgotten[hike.id] = Self.days(of: hike) }
            saved.forgotten.formUnion(all.map(\.id) + saved.efforts.map(\.id))
            (saved.efforts, saved.twins) = ([], [])
        }
    }

    private func finished(in hikes: HikeStore) -> [HikeRecording] { hikes.all().filter { $0.endedAt != nil } }

    /// Longer than this, s, is no recording of a hike: its end is damaged.
    private static let longest = 7 * 86400.0

    /// When the hike was. Nil when that can't be.
    private static func span(of hike: HikeRecording) -> (start: Double, end: Double)? {
        guard let end = hike.endedAt, HikeEffort.day(of: hike.startedAt, in: .gmt) != nil,
            (0...longest).contains(end - hike.startedAt)
        else { return nil }
        return (hike.startedAt, end)
    }

    /// Every day the hike was on, as in Greenwich: the same wherever the hiker has gone since. Only the first when its end
    /// is damaged.
    private static func days(of hike: HikeRecording) -> Set<Int> {
        guard let first = HikeEffort.day(of: hike.startedAt, in: .gmt) else { return [] }
        return Set(first...max(first, span(of: hike).flatMap { HikeEffort.day(of: $0.end, in: .gmt) } ?? first))
    }

    /// The watch and the iPhone have both recorded it: more than half of the shorter one is at the same time.
    private static func isSame(_ a: HikeRecording, _ b: HikeRecording) -> Bool {
        guard let a = span(of: a), let b = span(of: b) else { return false }
        return min(a.end, b.end) - max(a.start, b.start) > min(a.end - a.start, b.end - b.start) / 2
    }

    /// Of two hikes at the same time only the longer one counts.
    private static func twins(among hikes: [HikeRecording]) -> Set<HikeRecording.ID> {
        var twins: Set<HikeRecording.ID> = []
        let sorted = hikes.sorted { ($0.distance ?? 0, $0.id.uuidString) > ($1.distance ?? 0, $1.id.uuidString) }
        for (i, hike) in sorted.enumerated()
        where sorted[..<i].contains(where: { !twins.contains($0.id) && isSame(hike, $0) }) { twins.insert(hike.id) }
        return twins
    }
}
