import CryptoKit
import Foundation
import Synchronization

/// Which hikes were sent to TrailGood, or are to be: a small file for each line, and nothing in the hikes themselves.
///
/// The file is called `<key>.<hike>.<state>`, and the line is in it. It is written once, before the line goes, and then it only
/// gets another name, in one step. The key is all it takes to take a line back, so that works whatever became of what is in this
/// file or of any other. The service knows nothing but the hash of the key. A file goes only once the service has said that the
/// line is gone, or if the line never left.
///
/// What is to be deleted doesn't go any more. That is one more file, `stopped`, with the keys it is about: one write for all of them, which
/// counts from then on, whatever becomes of the names. Each "Send" has a new key, so an old mark never holds one back.
///
/// The folder isn't in backups, so neither the keys nor the secret ever leave this iPhone.
public struct SentHikes: Sendable {
    /// Turns the whole thing on. It needs the service, and the privacy policy has to say what is sent. When it is off, what was
    /// sent before can be taken back all the same.
    public static let isLive = true

    public enum State: String, Sendable {
        /// The hiker has tapped "Send", and it hasn't left yet.
        case waiting
        /// It may have arrived, but no answer came.
        case leaving
        case sent
        /// The hiker has taken it back, and the service hasn't heard of that yet.
        case takingBack
        /// It stays until the hike is deleted, as the next hike from there needs its circles.
        case takenBack
        /// The service has said that it doesn't take it, and it was never there. Trying the same again would not help.
        case refused
    }

    struct Entry: Equatable {
        let key: Data
        /// Nil once the hike is deleted here. The line still has to be taken back.
        var hike: HikeRecording.ID?
        var state: State
        /// What its file still says, when `stopped` has changed that.
        var fileState: State?

        /// What the service calls it.
        var name: String { SHA256.hash(data: key).hex }
        var fileName: String { "\(key.hex).\(hike?.uuidString ?? "gone").\((fileState ?? state).rawValue)" }
    }

    /// What is in the file.
    private struct Content: Codable {
        /// When the hiker tapped "Send", so never after it left.
        var made: Date
        var line: HikeLine
        /// The middles of its circles.
        var circles: [Coordinate]
    }

    /// Looking at the files and changing one is one step.
    private static let changes = Mutex(())
    private let folder: URL
    private var secretFile: URL { folder.appending(path: "secret") }
    private var stoppedFile: URL { folder.appending(path: "stopped") }
    /// Where a file is written before it gets its name.
    private var next: URL { folder.appending(path: "next") }
    /// The service deletes a line 365 days after it came. One that may have arrived is tried again only for as long as it would still
    /// be there, or it would come back and stay for another year. The rest is for a clock that was wrong.
    private static let mayComeAgain = -86_400.0...300 * 86_400.0
    var disk = Disk()
    var now: @Sendable () -> Date = { Date() }

    /// - Parameter folder: Nothing else may be in it.
    public init(folder: URL) { self.folder = folder }

    // MARK: Looking

    public var states: [HikeRecording.ID: State] {
        get throws {
            let pairs = try entries.compactMap { entry in entry.hike.map { ($0, entry.state) } }
            // A hike has more than one file only if something went wrong. What still may be there counts most.
            let order: [State] = [.takenBack, .refused, .waiting, .takingBack, .leaving, .sent]
            return Dictionary(pairs) { order.firstIndex(of: $0)! > order.firstIndex(of: $1)! ? $0 : $1 }
        }
    }

    /// Whether the service still has to hear of something, also of a hike that is deleted here.
    public var isWaiting: Bool {
        get throws { try entries.contains { [.waiting, .leaving, .takingBack].contains($0.state) } }
    }

    /// What was sent of a hike, or is to be. Nil when it can't be read.
    public func line(of hike: HikeRecording.ID) -> HikeLine? {
        Self.changes.withLock { _ in
            (try? list())?.filter { $0.hike == hike && $0.state != .takenBack }.compactMap { try? content(of: $0) }
                .first?.line
        }
    }

    /// The middles of all circles that were used, the oldest first, for the next hike from the same place.
    /// Throws when they can't be read now, as without them the same home would get another circle.
    public var circles: [Coordinate] {
        get throws {
            try Self.changes.withLock { _ in
                try list().filter { $0.hike != nil }.compactMap(content).sorted { $0.made < $1.made }.flatMap(\.circles)
            }
        }
    }

    /// Made once. If it is damaged, a new one is safe: each line that was sent has its circles in its own file, and those are used
    /// again before the secret is asked for a new one. Throws when it can't be read now.
    public func secret() throws -> Data {
        try Self.changes.withLock { _ in
            if let secret = try read(secretFile), secret.count == 32 { return secret }
            let secret = Self.random()
            try makeFolder()
            try disk.write(secret, to: secretFile)
            return secret
        }
    }

    var entries: [Entry] { get throws { try Self.changes.withLock { _ in try list() } } }

    // MARK: Changing

    /// The hiker has tapped "Send". False when it is on its way or there already, or can't be sent.
    @discardableResult
    public func send(_ cut: HikeCut, of hike: HikeRecording.ID) throws -> Bool {
        guard cut.problem == nil else { return false }
        return try Self.changes.withLock { _ in
            try settle()
            let old = try list().filter { $0.hike == hike }
            guard old.allSatisfy({ [.takenBack, .refused].contains($0.state) }) else { return false }
            try makeFolder()
            let content = Content(made: now(), line: cut.line, circles: cut.circles.map(\.middle))
            try disk.write(JSONEncoder().encode(content), to: next)
            for entry in old { try letGo(entry) }
            try disk.rename(next, to: file(of: Entry(key: Self.random(), hike: hike, state: .waiting)))
            return true
        }
    }

    /// One that hasn't left yet is taken back at once, and the service never hears of it.
    public func takeBack(_ hike: HikeRecording.ID) throws {
        try Self.changes.withLock { _ in
            for entry in try list() where entry.hike == hike { try takeBack(entry) }
        }
    }

    /// The hiker wants these hikes deleted, and that can take a while or fail. From here on nothing more of them leaves, and what may have arrived
    /// without an answer is taken back. What was sent goes once its hike is gone (`forget`). Afterwards it takes another tap on "Send".
    ///
    /// Throws when that can't be written down. Then nothing has changed, and nothing may be deleted.
    public func stopSending(_ isToGo: (HikeRecording.ID) -> Bool) throws {
        try Self.changes.withLock { _ in
            let all = try list()
            let stops = all.filter {
                [.waiting, .leaving].contains($0.state) && $0.hike.map(isToGo) ?? false
            }
            guard !stops.isEmpty else { return }
            let keys = (all.filter { $0.fileState != nil } + stops).map(\.key.hex)
            try disk.write(Data(keys.joined(separator: "\n").utf8), to: stoppedFile)
            // It counts already. What doesn't work now is done with the next round.
            try? settle()
        }
    }

    /// Gives the files of what was stopped their new names. Then `stopped` has done its work.
    private func settle() throws {
        guard try read(stoppedFile) != nil else { return }
        for entry in try list() where entry.fileState != nil { try move(entry, to: entry.state) }
        try disk.remove(stoppedFile)
    }

    private func takeBack(_ entry: Entry) throws {
        switch entry.state {
        case .waiting: try move(entry, to: .takenBack)
        case .leaving, .sent: try move(entry, to: .takingBack)
        case .takingBack, .takenBack, .refused: break
        }
    }

    /// Hikes were deleted here. What was sent of them is taken back too. What doesn't work now, or was cut off as the app was closed,
    /// is done the next time.
    public func forget(_ isGone: (HikeRecording.ID) -> Bool) {
        Self.changes.withLock { _ in
            try? settle()
            for entry in (try? list()) ?? [] where entry.hike.map(isGone) ?? false { try? letGo(entry) }
            for entry in (try? list()) ?? [] where entry.hike == nil && disk.size(of: file(of: entry)) != 0 {
                try? disk.empty(file(of: entry))
            }
            for file in [next, next.appendingPathExtension("new"), stoppedFile.appendingPathExtension("new")] {
                try? disk.remove(file)
            }
        }
    }

    /// Right before it leaves: from now on it may be there, whatever happens. Nil when the hiker has taken it back.
    ///
    /// - Returns: What to send, and whether it may have been there before.
    func leaves(_ key: Data) throws -> (line: HikeLine, wasMaybeThere: Bool)? {
        try Self.changes.withLock { _ in
            guard let entry = try list().first(where: { $0.key == key }), [.waiting, .leaving].contains(entry.state)
            else { return nil }
            guard let content = try content(of: entry),
                entry.state == .waiting || Self.mayComeAgain.contains(now().timeIntervalSince(content.made))
            else {
                // Damaged, or too old. It may be there all the same. The hiker can send it again then.
                try takeBack(entry)
                return nil
            }
            if entry.state == .waiting { try move(entry, to: .leaving) }
            return (content.line, entry.state == .leaving)
        }
    }

    /// What became of one that was leaving. One that was taken back meanwhile still has to be taken back there.
    func hasLeft(_ key: Data, now state: State) throws {
        try Self.changes.withLock { _ in
            for entry in try list() where entry.key == key && entry.state == .leaving { try move(entry, to: state) }
        }
    }

    /// The service has deleted it, and will not store it any more.
    func isGone(_ key: Data) throws {
        try Self.changes.withLock { _ in
            for entry in try list() where entry.key == key {
                if entry.hike == nil { try disk.remove(file(of: entry)) } else { try move(entry, to: .takenBack) }
            }
        }
    }

    // MARK: The files

    private static func random() -> Data { SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) } }

    private func file(of entry: Entry) -> URL { folder.appending(path: entry.fileName) }

    private func makeFolder() throws {
        try disk.makeFolder(folder)
        try disk.excludeFromBackups(folder)
    }

    /// Nil when it isn't there. Throws when it can't be read now, such as on a locked phone.
    private func read(_ file: URL) throws -> Data? {
        do { return try Data(contentsOf: file) } catch CocoaError.fileReadNoSuchFile { return nil }
    }

    /// As it is now, also when a file still has its old name. Whatever else is in the folder is left alone.
    private func list() throws -> [Entry] {
        let isStopped = try stopped()
        do {
            return try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted().compactMap(Entry.init)
                .map { isStopped($0) ? $0.stopped : $0 }
        } catch CocoaError.fileReadNoSuchFile { return [] }
    }

    /// If the file is damaged, nobody knows what it was about, so nothing that waits goes without another tap.
    private func stopped() throws -> (Entry) -> Bool {
        guard let data = try read(stoppedFile) else { return { _ in false } }
        let keys = String(decoding: data, as: UTF8.self).split(separator: "\n").map { Data(hex: String($0)) }
        guard !keys.isEmpty, keys.allSatisfy({ $0?.count == 32 }) else { return { _ in true } }
        return { keys.contains($0.key) }
    }

    /// Nil when it is damaged.
    private func content(of entry: Entry) throws -> Content? {
        try read(file(of: entry)).flatMap { try? JSONDecoder().decode(Content.self, from: $0) }
    }

    private func move(_ entry: Entry, to state: State) throws {
        try disk.rename(file(of: entry), to: file(of: Entry(key: entry.key, hike: entry.hike, state: state)))
    }

    /// The hike is gone or sent again. If the line may be at the service, the key stays until it isn't. `forget` empties the file.
    private func letGo(_ entry: Entry) throws {
        switch entry.state {
        case .waiting, .takenBack, .refused: try disk.remove(file(of: entry))
        case .leaving, .sent, .takingBack:
            try disk.rename(file(of: entry), to: file(of: Entry(key: entry.key, hike: nil, state: .takingBack)))
        }
    }
}

extension SentHikes.Entry {
    /// The same once its hike is to be deleted: what never left stays here, and what may be there is taken back.
    fileprivate var stopped: Self {
        switch state {
        case .waiting: Self(key: key, hike: hike, state: .takenBack, fileState: .waiting)
        case .leaving: Self(key: key, hike: hike, state: .takingBack, fileState: .leaving)
        case .sent, .takingBack, .takenBack, .refused: self
        }
    }

    init?(_ fileName: String) {
        let parts = fileName.split(separator: ".").map(String.init)
        guard parts.count == 3, let key = Data(hex: parts[0]), key.count == 32,
            let state = SentHikes.State(rawValue: parts[2])
        else { return nil }
        self.init(key: key, hike: UUID(uuidString: parts[1]), state: state)
    }
}
