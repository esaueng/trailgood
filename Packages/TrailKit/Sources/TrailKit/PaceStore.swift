import Foundation
import Synchronization

/// What the app has learned about how fast the hiker is, and what they have set themselves: one small file on the device.
///
/// It keeps a few numbers for each hike and works out the pace from those, so that is quick however many there are. A hike
/// that is deleted takes its numbers with it.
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
        /// On level ground, s for each metre.
        var byHand: Double?

        init() {}

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            byHand = try? values.decodeIfPresent(Double.self, forKey: .byHand)
            forgotten = (try? values.decodeIfPresent(Set<HikeRecording.ID>.self, forKey: .forgotten)) ?? []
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
        let known = saved
        for hike in finished(in: hikes)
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
            saved.forgotten = saved.forgotten.filter(hikes.hasFolder)
            // One that teaches nothing, such as without its fixes, must not hide the other.
            let useful = Set(saved.efforts.filter(\.isWorthLearningFrom).map(\.id))
            saved.twins = Self.twins(
                among: left.filter { useful.contains($0.id) || saved.forgotten.contains($0.id) },
                forgotten: saved.forgotten
            ).intersection(useful)
        }
    }

    /// Forgets all that was learned, for good: the hikes are kept, but nothing is learned from them again. What was set by
    /// hand stays.
    public func forget(_ hikes: HikeStore) throws {
        let all = finished(in: hikes).map(\.id)
        try change { saved in
            saved.forgotten.formUnion(all + saved.efforts.map(\.id))
            (saved.efforts, saved.twins) = ([], [])
        }
    }

    private func finished(in hikes: HikeStore) -> [HikeRecording] { hikes.all().filter { $0.endedAt != nil } }

    /// Of two hikes at the same time only the longer one counts, and neither when one was forgotten.
    private static func twins(
        among hikes: [HikeRecording], forgotten: Set<HikeRecording.ID>
    ) -> Set<HikeRecording.ID> {
        var twins: Set<HikeRecording.ID> = []
        func rank(_ hike: HikeRecording) -> (Int, Double, String) {
            (forgotten.contains(hike.id) ? 1 : 0, hike.distance ?? 0, hike.id.uuidString)
        }
        let sorted = hikes.sorted { rank($0) > rank($1) }
        for (i, hike) in sorted.enumerated() {
            guard let end = hike.endedAt else { continue }
            let isTwin = sorted[..<i].contains { other in
                guard !twins.contains(other.id), let otherEnd = other.endedAt else { return false }
                let both = min(end, otherEnd) - max(hike.startedAt, other.startedAt)
                return both > (end - hike.startedAt) / 2
            }
            if isTwin { twins.insert(hike.id) }
        }
        return twins
    }
}
