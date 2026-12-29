import CryptoKit
import Foundation
import Synchronization

/// Which hikes were sent to TrailGood, or are to be: one small file beside the hikes, and nothing in the hikes themselves.
///
/// It has the only key to each hike that was sent. Whoever has the key can take the hike back, and the service knows nothing but
/// its hash. The file isn't in backups, so neither the keys nor the secret ever leave this iPhone.
///
/// Each hike has a line of its own in the file, so that damage takes only that one along.
public struct SentHikes: Sendable {
    /// Turns the whole thing on. It needs the service, and the privacy policy has to say what is sent. When it is off, what was
    /// sent before can be taken back all the same.
    public static let isLive = true

    public enum State: String, Sendable, Codable {
        /// The hiker has tapped "Send", and it hasn't left yet.
        case waiting
        case sent
        /// The hiker has taken it back, and the service hasn't heard of that yet.
        case takingBack
        case takenBack
        /// The service doesn't take it. Trying the same again would not help.
        case refused
    }

    struct Entry: Codable, Equatable {
        /// Nil once the hike is deleted here. The copy still has to be taken back.
        var hike: HikeRecording.ID?
        var state: State
        /// Nil when there can be nothing at the service any more.
        var key: Data?
        /// What was sent, or is to be. Nil once it was taken back.
        var line: HikeLine?
        /// The middles of its circles.
        var circles: [Coordinate]
        /// It may have arrived, also when no answer came.
        var mayBeThere = false

        /// The name of the hike at the service.
        var name: String? { key.map(SentHikes.name) }
    }

    private struct Saved: Equatable {
        static let version = 2

        var secret: Data?
        /// In the order in which they were sent.
        var hikes: [Entry] = []
        /// Something in the file couldn't be read, is missing, or is from another version of the app.
        var isDamaged = false
    }

    /// The file is one of these after the other, as JSON: first the version with how many lines follow, then the secret and each
    /// hike.
    private struct Line: Codable {
        var version: Int?
        var count: Int?
        var secret: Data?
        var hike: Entry?
    }

    /// Reading the file and writing it back changed is one step.
    private static let changes = Mutex(())
    private let file: URL
    var disk = Disk()

    /// - Parameter folder: Where the file is, and copies of it from before it was damaged. Nothing else may be in it.
    public init(folder: URL) {
        file = folder.appending(path: "sent.json")
        // Each time the app opens, also when nobody ever sends a hike again.
        removeOldCopies()
    }

    /// What the service calls a hike: the SHA-256 of its key.
    static func name(of key: Data) -> String { SHA256.hash(data: key).hex }

    private static func random() -> Data { SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) } }

    // MARK: Looking

    /// None when the file can't be read now.
    public var states: [HikeRecording.ID: State] { (try? readStates()) ?? [:] }

    public func readStates() throws -> [HikeRecording.ID: State] {
        let pairs = try load().hikes.compactMap { entry in entry.hike.map { ($0, entry.state) } }
        return Dictionary(pairs) { $1 }
    }

    /// What was sent of a hike, or is to be.
    public func line(of hike: HikeRecording.ID) -> HikeLine? { entries.last { $0.hike == hike }?.line }

    /// The middles of all circles that were used, the oldest first, for the next hike from the same place.
    /// Throws when they can't be read now, as without them the same home would get another circle.
    public var circles: [Coordinate] { get throws { try load().hikes.flatMap(\.circles) } }

    /// Made once.
    public func secret() throws -> Data {
        if let secret = try load().secret { return secret }
        try change { if $0.secret == nil { $0.secret = Self.random() } }
        guard let secret = try load().secret else { throw CocoaError(.fileReadCorruptFile) }
        return secret
    }

    var entries: [Entry] { (try? load())?.hikes ?? [] }

    // MARK: Changing

    /// The hiker has tapped "Send". False when it is on its way or there already, or can't be sent.
    @discardableResult
    public func send(_ cut: HikeCut, of hike: HikeRecording.ID) throws -> Bool {
        guard cut.problem == nil else { return false }
        return try change { saved in
            if let old = saved.hikes.firstIndex(where: { $0.hike == hike }) {
                guard [.takenBack, .refused].contains(saved.hikes[old].state) else { return false }
                saved.hikes.remove(at: old)
            }
            saved.hikes.append(
                Entry(
                    hike: hike, state: .waiting, key: Self.random(), line: cut.line, circles: cut.circles.map(\.middle))
            )
            return true
        }
    }

    /// One that hasn't left yet is taken back at once, and the service never hears of it.
    public func takeBack(_ hike: HikeRecording.ID) throws {
        try change { saved in
            guard let index = saved.hikes.firstIndex(where: { $0.hike == hike }) else { return }
            Self.takeBack(&saved.hikes[index])
        }
    }

    /// The hike was deleted here. What was sent of it is taken back too.
    public func forget(_ hike: HikeRecording.ID) throws { try forget { $0 == hike } }

    /// The same for every hike that isn't there any more.
    func forget(_ isGone: (HikeRecording.ID) -> Bool) throws {
        try change { saved in
            saved.hikes = saved.hikes.compactMap { entry in
                guard let hike = entry.hike, isGone(hike) else { return entry }
                var entry = entry
                Self.takeBack(&entry)
                entry.hike = nil
                return entry.state == .takingBack ? entry : nil
            }
        }
    }

    private static func takeBack(_ entry: inout Entry) {
        guard [.waiting, .sent].contains(entry.state) else { return }
        entry.line = nil
        if entry.mayBeThere {
            entry.state = .takingBack
        } else {
            (entry.state, entry.key) = (.takenBack, nil)
        }
    }

    /// Right before it leaves: from now on it may be there, whatever happens. Nil when the hiker has taken it back.
    ///
    /// - Returns: What to send, and whether it may have been there before.
    func leaves(_ name: String) throws -> (line: HikeLine, wasMaybeThere: Bool)? {
        try change { saved in
            guard let index = saved.hikes.firstIndex(where: { $0.name == name }), saved.hikes[index].state == .waiting,
                let line = saved.hikes[index].line
            else { return nil }
            defer { saved.hikes[index].mayBeThere = true }
            return (line, saved.hikes[index].mayBeThere)
        }
    }

    /// There was no connection, so it is here as before. One that was taken back meanwhile never left.
    func hasNotLeft(_ name: String) throws {
        try change { saved in
            guard let index = saved.hikes.firstIndex(where: { $0.name == name }) else { return }
            if saved.hikes[index].state == .takingBack { return Self.isGone(index, &saved) }
            saved.hikes[index].mayBeThere = false
        }
    }

    /// It has arrived. One that was taken back meanwhile still has to go.
    func arrived(_ name: String) throws {
        try change { saved in
            guard let index = saved.hikes.firstIndex(where: { $0.name == name }), saved.hikes[index].state == .waiting
            else { return }
            saved.hikes[index].state = .sent
        }
    }

    /// One that was taken back meanwhile still has to be taken back there: an earlier try can be on its way.
    func wasRefused(_ name: String) throws {
        try change { saved in
            guard let index = saved.hikes.firstIndex(where: { $0.name == name }), saved.hikes[index].state == .waiting
            else { return }
            (saved.hikes[index].state, saved.hikes[index].key, saved.hikes[index].line) = (.refused, nil, nil)
        }
    }

    /// The service has deleted it, and will not store it any more.
    func isGone(_ name: String) throws {
        try change { saved in
            if let index = saved.hikes.firstIndex(where: { $0.name == name }) { Self.isGone(index, &saved) }
        }
    }

    private static func isGone(_ index: Int, _ saved: inout Saved) {
        guard saved.hikes[index].hike != nil else {
            saved.hikes.remove(at: index)
            return
        }
        (saved.hikes[index].state, saved.hikes[index].key, saved.hikes[index].line) = (.takenBack, nil, nil)
    }

    // MARK: The file

    /// Throws when the file is there but can't be read now, such as on a locked phone: then it must not be written over, as the
    /// keys in it are the only ones.
    private func load() throws -> Saved {
        let data: Data
        do { data = try Data(contentsOf: file) } catch CocoaError.fileReadNoSuchFile { return Saved() }
        let texts = data.split(separator: 0x0A).map { Data($0) }
        let lines = texts.map { try? JSONDecoder().decode(Line.self, from: $0) }
        var saved = Saved()
        // Only a file that is understood in full may be written over without a copy.
        if lines.first??.version != Saved.version || lines.first??.count != lines.count - 1 { saved.isDamaged = true }
        for (index, line) in lines.enumerated() {
            if let secret = line?.secret {
                saved.secret = secret
            } else if let hike = line?.hike {
                saved.hikes.append(hike)
            } else if index > 0 || line == nil {
                saved.isDamaged = true
                if let entry = Entry(whatIsLeftOf: texts[index]) { saved.hikes.append(entry) }
            }
        }
        return saved
    }

    private func write(_ saved: Saved) throws {
        var lines = saved.secret.map { [Line(secret: $0)] } ?? []
        lines += saved.hikes.map { Line(hike: $0) }
        lines.insert(Line(version: Saved.version, count: lines.count), at: 0)
        // JSON has no line breaks of its own.
        try disk.write(Data(lines.map { try JSONEncoder().encode($0) }.joined(separator: [0x0A])), to: file)
    }

    private static let copy = "sent-damaged-"
    /// The service has nothing for longer than this, s, so no key in a copy is good for anything any more.
    private static let keepsCopies = 366 * 86_400.0

    /// What can't be read now, somebody may still be able to read later. In the same folder, so not in backups either.
    private func keepCopy() throws {
        let folder = file.deletingLastPathComponent()
        try disk.copy(file, to: folder.appending(path: "\(Self.copy)\(UUID()).json"))
    }

    private var copies: [URL] {
        disk.contents(of: file.deletingLastPathComponent()).filter { $0.lastPathComponent.hasPrefix(Self.copy) }
    }

    /// No hike is left on this iPhone. Once all that was sent is taken back too, nobody needs a copy any more.
    func noHikeIsLeft() throws {
        guard !copies.isEmpty else { return }
        try Self.changes.withLock { _ in
            let saved = try load()
            guard saved.hikes.isEmpty, !saved.isDamaged else { return }
            for copy in copies { try disk.remove(copy) }
        }
    }

    private func removeOldCopies() {
        for copy in copies {
            let made = (try? copy.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            if let made, -made.timeIntervalSinceNow > Self.keepsCopies { try? disk.remove(copy) }
        }
    }

    @discardableResult
    private func change<Result>(_ change: (inout Saved) -> Result) throws -> Result {
        try Self.changes.withLock { _ in
            let before = try load()
            var after = before
            let result = change(&after)
            guard after != before else { return result }
            let folder = file.deletingLastPathComponent()
            try disk.makeFolder(folder)
            try disk.excludeFromBackups(folder)
            // If that fails, nothing is written.
            if before.isDamaged { try keepCopy() }
            try write(after)
            return result
        }
    }
}

extension SentHikes.Entry {
    /// From a line that is damaged. The key matters most: with it the hike can still be taken back. Nil without one.
    init?(whatIsLeftOf line: Data) {
        guard let all = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
            let entry = all["hike"] as? [String: Any]
        else { return nil }
        func read<Value: Decodable>(_ value: Any?) -> Value? {
            guard let value, let data = try? JSONSerialization.data(withJSONObject: [value]) else { return nil }
            return (try? JSONDecoder().decode([Value].self, from: data))?.first
        }
        guard let key: Data = read(entry["key"]), key.count == 32 else { return nil }
        let state: SentHikes.State? = read(entry["state"])
        var line: HikeLine? = read(entry["line"])
        let hike: HikeRecording.ID? = read(entry["hike"])
        // One that can't be sent any more, or of which nobody knows whose copy it is or how it stands, is taken back: then it is
        // nowhere.
        let isGood = hike != nil && (state == .sent || state == .waiting && line != nil)
        if !isGood { line = nil }
        self.init(
            hike: hike, state: isGood ? state! : .takingBack, key: key, line: line,
            circles: (entry["circles"] as? [Any] ?? []).compactMap { read($0) }, mayBeThere: true)
    }
}
