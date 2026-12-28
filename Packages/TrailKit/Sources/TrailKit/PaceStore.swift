import Foundation
import Synchronization

/// What the app has learned about how fast the hiker is, and what they have set themselves: one small file on the device.
///
/// It keeps a few numbers for each hike and works out the pace from those, so that is quick however many there are. A hike
/// that is deleted takes its numbers with it. When the hiker has it all forgotten, only the moment they did is kept, and no
/// hike from before that teaches anything again: not one still on its way from the watch either.
public struct PaceStore: Sendable {
    /// All that is saved. What can't be read is made again from the hikes, but for what the hiker has set.
    struct Saved: Sendable, Equatable, Codable {
        /// Of the way the numbers of a hike are found. With another they are all found again.
        static let version = 1

        var version = Saved.version
        var efforts: [HikeEffort] = []
        /// Hikes that are recorded twice, on the watch and the iPhone, and count only once.
        var twins: Set<HikeRecording.ID> = []
        /// When the hiker last wanted all forgotten, Unix seconds. Only hikes that began later count.
        var forgottenAt: Double?
        /// On level ground, s for each metre.
        var byHand: Double?
        /// There was such a moment, but the file is damaged there.
        var isMomentLost = false

        private enum CodingKeys: CodingKey { case version, efforts, twins, forgottenAt, byHand }

        init() {}

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            byHand = try? values.decodeIfPresent(Double.self, forKey: .byHand)
            forgottenAt = try? values.decodeIfPresent(Double.self, forKey: .forgottenAt)
            if let moment = forgottenAt, HikeEffort.day(of: moment, in: .gmt) == nil { forgottenAt = nil }
            isMomentLost = values.contains(.forgottenAt) && forgottenAt == nil
            guard (try? values.decode(Int.self, forKey: .version)) == Self.version,
                let efforts = try? values.decode([HikeEffort].self, forKey: .efforts)
            else { return }
            self.efforts = efforts
            twins = (try? values.decodeIfPresent(Set<HikeRecording.ID>.self, forKey: .twins)) ?? []
        }

        var learned: PersonalPace { PaceLearner.learn(from: efforts.filter { !twins.contains($0.id) }) }
        var pace: PersonalPace { byHand.map(learned.set(byHand:)) ?? learned }

        /// The replay takes no fix from before the start, so that is all there is to look at.
        func isToLearn(_ hike: HikeRecording, now: Double) -> Bool {
            hike.startedAt > forgottenAt ?? -.infinity && hike.startedAt <= now
                && !efforts.contains { $0.id == hike.id }
        }
    }

    /// Reading the file and writing it back changed is one step: a hike can come from the watch while another is read.
    private static let changes = Mutex(())
    private let file: URL
    var disk = Disk()
    var now: @Sendable () -> Double = { Date.now.timeIntervalSince1970 }

    /// - Parameter folder: Where the file is, apart from the hikes.
    public init(folder: URL) { file = folder.appending(path: "pace.json") }

    /// The pace to start a hike with: the one set by hand, or else what was learned, or the rule when that is nothing.
    public var pace: PersonalPace { saved.pace }
    /// What was learned, also while another one is set by hand.
    public var learned: PersonalPace { saved.learned }
    /// On level ground, s for each metre. Nil when it is automatic.
    public var setByHand: Double? { saved.byHand }
    /// The pace to start a hike with, and what was learned. Throws when that can't be read now, such as on a locked phone, while
    /// `pace` and `learned` are the rule then.
    public func read() throws -> (pace: PersonalPace, learned: PersonalPace) {
        let saved = try load()
        return (saved.pace, saved.learned)
    }
    /// What is known of each hike, the newest first, to show it.
    public var efforts: [HikeEffort] {
        saved.efforts.sorted { ($0.day, $0.id.uuidString) > ($1.day, $1.id.uuidString) }
    }

    /// What the app has learned from one hike. Nil while it hasn't looked at that hike yet, or can't say now.
    public func lesson(of id: HikeRecording.ID) -> PaceLesson? {
        guard let saved = try? load(), let effort = saved.efforts.first(where: { $0.id == id }) else { return nil }
        let (pace, counted) = PaceLearner.find(from: saved.efforts.filter { !saved.twins.contains($0.id) })
        let result: PaceLesson.Result =
            if saved.twins.contains(id) {
                .twin
            } else if !effort.isWorthLearningFrom {
                effort.distance < HikeEffort.least.distance || effort.time < HikeEffort.least.time
                    ? .tooShort : .unusual
            } else {
                counted.contains(id) ? .learned(others: counted.count - 1) : .unusual
            }
        return PaceLesson(result: result, pace: pace, isSetByHand: saved.byHand != nil)
    }

    var saved: Saved { (try? load()) ?? Saved() }

    /// Throws when the file is there but can't be read now, such as on a locked phone: then it must not be written over.
    private func load() throws -> Saved {
        let data: Data
        do { data = try Data(contentsOf: file) } catch CocoaError.fileReadNoSuchFile { return Saved() }
        var saved = Saved()
        do { saved = try JSONDecoder().decode(Saved.self, from: data) } catch {
            saved.isMomentLost = data.range(of: Data("forgottenAt".utf8)) != nil
        }
        // Nobody knows any more which hikes were from before it. So none of those until now count.
        if saved.isMomentLost { (saved.forgottenAt, saved.efforts, saved.twins) = (now(), [], []) }
        return saved
    }

    private func change(_ change: (inout Saved) -> Void) throws {
        try Self.changes.withLock { _ in
            let before = try load()
            var after = before
            after.isMomentLost = false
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
        let known = try load()
        for hike in finished(in: hikes) where known.isToLearn(hike, now: now()) {
            if Task.isCancelled { break }
            // One that can't be read now is tried again the next time.
            guard let effort = try? hikes.effort(of: hike) else { continue }
            try change { saved in
                // Unless all was forgotten, or it was read by somebody else, meanwhile.
                if saved.isToLearn(hike, now: now()) { saved.efforts.append(effort) }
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

    /// Forgets all that was learned, for good: the hikes are kept, but nothing is learned again from any that began before
    /// `moment`. What was set by hand stays.
    public func forget(at moment: Double) throws {
        try change { saved in
            // Only ever later.
            saved.forgottenAt = max(saved.forgottenAt ?? moment, moment)
            (saved.efforts, saved.twins) = ([], [])
        }
    }

    private func finished(in hikes: HikeStore) -> [HikeRecording] { hikes.all().filter { $0.endedAt != nil } }

    /// Longer than this, s, is no recording of a hike: its end is damaged.
    private static let longest = 7 * 86400.0

    /// When the hike was. Nil when that can't be.
    private static func span(of hike: HikeRecording) -> (start: Double, end: Double)? {
        guard let end = hike.endedAt, (0...longest).contains(end - hike.startedAt) else { return nil }
        return (hike.startedAt, end)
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

/// What one finished hike has taught the app about how fast the hiker is.
public struct PaceLesson: Sendable, Hashable {
    public enum Result: Sendable, Hashable {
        /// The pace is from this hike and so many others.
        case learned(others: Int)
        /// Too short to say anything.
        case tooShort
        /// Much slower or faster than the others, or than anybody hikes. It says little about what is usual.
        case unusual
        /// The watch and the iPhone have both recorded it, and the other recording counts.
        case twin
    }

    public let result: Result
    /// What is learned by now from all hikes together.
    public let pace: PersonalPace
    /// The hiker has set another one, which goes on to count.
    public let isSetByHand: Bool
}
