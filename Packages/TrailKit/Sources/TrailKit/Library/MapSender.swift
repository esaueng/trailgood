import Foundation
import Observation

/// What `MapSender` needs of the system, so that a test can stand in for it.
@MainActor
public protocol MapEnd {
    /// The same place as `WatchEnd.folder`.
    var folder: URL? { get }
    /// What the watch has said last about its maps. Nil before its app was ever opened, and from one that doesn't know them.
    var mapWord: MapWord? { get }
    /// The same as `WatchEnd.aside`.
    var aside: AsideWord { get }
    /// Newer trails, closures or routes are on their way there. They go before any map.
    var hasOthers: Bool { get }
    /// The system keeps it until the watch has got it, and goes on without the app.
    /// - Parameter hash: Which map it is.
    func send(map: URL, hash: String)
    /// Takes one back that hasn't arrived yet.
    func takeBack(map hash: String)
}

/// Where the maps come from.
public protocol MapSource: Sendable {
    /// Gets a map, checks it and puts it at `place`. Only over Wi-Fi, and it waits for that by itself.
    func getWatchMap(_ hash: String, to place: URL) async throws
    /// Nobody needs one now. What has come of it goes.
    func stopWatchMap() async
}

extension Library: MapSource {}

/// Gets the maps from close up for the watch, one after the other, and hands them over: all of the state, as nobody has to pick
/// anything. What the watch says it has counts in the end, as with the trails.
///
/// What the server sees of it says nothing about the hiker: neither where they are nor where they hiked has a part in what is asked for
/// next. First come the regions whose map is on this iPhone, which the server was asked for before, and then the rest in the order of the
/// index, which is the same for everyone.
@MainActor @Observable
public final class MapSender {
    /// What came of sending one.
    struct Sent: Codable, Equatable {
        /// The file it is in here, for as long as the system or this needs it.
        var file: HikeOutbox.Sent
        /// The system has it, or has brought it there.
        var isHandedOver = false
        /// How often that was.
        var times = 0

        /// How long to wait for the watch to say that it has it, s. It can be off, in the middle of a hike, or have had no room. Each time
        /// longer, as a map takes some battery on both.
        var patience: Double { EditionSender.Sent.patience * [1, 3, 7][min(max(times - 1, 0), 2)] }
    }

    /// Why nothing goes on now, although it could.
    public enum Pause: Sendable { case hike, lowPower }

    /// How it stands, as far as it is known.
    public enum State: Sendable, Equatable {
        /// The trails here name no such maps yet.
        case notPublished
        /// The watch has said nothing about maps.
        case unknown
        case known(Known)

        public struct Known: Sendable, Equatable {
            /// The regions there are, and those that the watch has said it has a map of.
            public var regions: Int
            public var there: Int
            /// Of those, the ones there is a newer map of.
            public var older = 0
            /// What all of them take, bytes.
            public var bytes: Int
            /// The watch has stopped with these, and leaves them aside.
            public var aside = 0
            /// How much has to be free there for the next one, bytes. Nil when there is room.
            public var bytesToFree: Int?
            /// Nothing is missing, and nothing is older.
            public var isWhole: Bool { there == regions && older == 0 }
        }
    }

    private static let sentFile = "maps.json"
    private static let kind = "map"
    /// Copies on this iPhone at the same time: one is on its way to the watch while the next one comes.
    private static let mostCopies = 2

    @ObservationIgnored private let link: any MapEnd
    @ObservationIgnored private let source: any MapSource
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private var edition: Edition?
    /// The hash of the one that is on its way to this iPhone.
    @ObservationIgnored private var fetching: String?
    @ObservationIgnored private var fetch: Task<Void, Never>?
    @ObservationIgnored private var stopping: Task<Void, Never>?

    /// The hiker wants these maps on the watch.
    public var isOn: Bool
    public var pause: Pause?
    /// The regions whose own map is on this iPhone.
    @ObservationIgnored public var here: Set<Region.ID> = []
    public private(set) var state = State.unknown

    /// Whoever changes `isOn`, `pause` or `here` calls `look` after that.
    public init(link: any MapEnd, source: any MapSource, isOn: Bool = true, now: @escaping () -> Date = { .now }) {
        (self.link, self.source, self.isOn, self.now) = (link, source, isOn, now)
    }

    /// `edition` is the one the phone uses now.
    public func offer(_ edition: Edition) {
        guard edition.number >= self.edition?.number ?? 0 else { return }
        self.edition = edition
        look()
    }

    // MARK: What is due

    /// The next map to get. Nil when nothing is due now.
    static func next(
        _ maps: [(region: Region.ID, file: AppFile)], here: Set<Region.ID>, for word: MapWord,
        after sent: [String: Sent], now: Double
    ) -> AppFile? {
        // What the watch hasn't counted yet.
        let underWay = maps.filter { sent[$0.file.sha256].map { isWaiting($0, now) } ?? false }
        let room = word.room * 1_000_000 - underWay.reduce(0) { $0 + $1.file.bytes }
        return (maps.filter { here.contains($0.region) } + maps.filter { !here.contains($0.region) }).map(\.file)
            .first { file in
                word.wants.contains(file.sha256) && file.bytes <= room
                    && sent[file.sha256].map { !isWaiting($0, now) } ?? true
            }
    }

    /// One that would do is on its way or has just arrived, or it has failed a moment ago. A clock that was set back must not hold it up.
    private static func isWaiting(_ sent: Sent, _ now: Double) -> Bool {
        let wait = sent.file.hasFailed ? sent.file.wait(isNear: false) : sent.isHandedOver ? sent.patience : 0
        return abs(now - sent.file.at) < wait
    }

    static func state(
        _ maps: [(region: Region.ID, file: AppFile)], word: MapWord?, aside: AsideWord
    ) -> State {
        guard !maps.isEmpty else { return .notPublished }
        guard let word else { return .unknown }
        let there = maps.filter { word.has[$0.region] != nil }
        let missing = maps.filter { word.has[$0.region] != $0.file.sha256 }
        var known = State.Known(regions: maps.count, there: there.count, bytes: maps.reduce(0) { $0 + $1.file.bytes })
        known.older = there.count { word.has[$0.region] != $0.file.sha256 }
        known.aside = missing.count { aside.maps.contains($0.file.sha256) }
        let wanted = missing.filter { word.wants.contains($0.file.sha256) }
        if let least = wanted.map(\.file.bytes).min(), least > word.room * 1_000_000 {
            known.bytesToFree = least - word.room * 1_000_000
        }
        return .known(known)
    }

    // MARK: Sending

    /// Does what is due. To be called whenever the watch may have said something, can be reached again, or anything else has changed that this
    /// goes by. It waits for nothing.
    public func look() {
        let maps = edition?.watchMaps ?? []
        if edition != nil {
            let new = Self.state(maps, word: link.mapWord, aside: link.aside)
            if new != state { state = new }
        }
        guard edition != nil, let folder = link.folder else { return }
        guard isOn, let word = link.mapWord else {
            // An older app is there now, or the hiker doesn't want them.
            stopFetching(isForGood: true)
            return takeBackAll(in: folder)
        }
        var sent = readSent(in: folder)
        let wanted = word.wants.intersection(maps.map(\.file.sha256))
        for (hash, one) in sent where !wanted.contains(hash) {
            // The watch has it, or there is a newer one.
            takeBack(hash, one, in: folder)
            sent[hash] = nil
            if fetching == hash { stopFetching(isForGood: true) }
        }
        if pause != nil { stopFetching() }
        guard pause == nil, !link.hasOthers else {
            // What hasn't arrived waits here, and goes there after that.
            for (hash, one) in sent where one.isHandedOver && isHere(one, in: folder) {
                sent[hash] = putBack(hash, one, in: folder)
            }
            _ = save(sent, in: folder)
            return
        }
        let time = now().timeIntervalSince1970
        for (hash, one) in sent where isHere(one, in: folder) && fetching != hash && !Self.isWaiting(one, time) {
            var one = one.isHandedOver ? putBack(hash, one, in: folder) : one
            one.file = HikeOutbox.Sent(one.file.file, at: time, after: one.file)
            (one.isHandedOver, one.times) = (true, one.times + 1)
            sent[hash] = one
            // Where this can't be noted, nothing is sent: it would be sent again and again.
            guard save(sent, in: folder) else { return }
            link.send(map: folder.appending(path: one.file.file), hash: hash)
        }
        _ = save(sent, in: folder)
        removeFiles(except: sent.values, in: folder)
        if fetching == nil, sent.values.count(where: { isHere($0, in: folder) }) < Self.mostCopies,
            let file = Self.next(maps, here: here, for: word, after: sent, now: time)
        {
            get(file, sent, to: folder, at: time)
        }
    }

    private func get(_ file: AppFile, _ sent: [String: Sent], to folder: URL, at time: Double) {
        let (hash, place) = (file.sha256, folder.appending(path: "\(UUID().uuidString).\(Self.kind)"))
        var sent = sent
        sent[hash] = Sent(
            file: HikeOutbox.Sent(place.lastPathComponent, at: time, after: sent[hash]?.file),
            times: sent[hash]?.times ?? 0)
        guard save(sent, in: folder) else { return }
        fetching = hash
        fetch = Task { [source, stopping] in
            await stopping?.value
            var hasFailed = false
            do { try await source.getWatchMap(hash, to: place) } catch is CancellationError {} catch {
                hasFailed = true
            }
            // It was stopped, and something else can be wanted by now.
            guard !Task.isCancelled, fetching == hash else { return }
            fetching = nil
            if hasFailed { fail(place.lastPathComponent) }
            look()
        }
    }

    /// - Parameter isForGood: What has come of it goes too, also from before the app was closed.
    func stopFetching(isForGood: Bool = false) {
        fetch?.cancel()
        (fetch, fetching) = (nil, nil)
        guard isForGood else { return }
        stopping = Task { [source, stopping] in
            await stopping?.value
            await source.stopWatchMap()
        }
    }

    /// Waits until nothing goes on by itself any more. Only tests call it.
    func settle() async {
        while let running = fetch {
            await running.value
            if running == fetch { break }
        }
        await stopping?.value
    }

    /// The system is done with a map.
    public func isDone(with map: URL, hasFailed: Bool) {
        // It is sent again from the same file.
        if hasFailed { fail(map.lastPathComponent) } else { try? FileManager.default.removeItem(at: map) }
        look()
    }

    private func fail(_ file: String) {
        guard let folder = link.folder else { return }
        var sent = readSent(in: folder)
        guard let hash = sent.first(where: { $0.value.file.file == file })?.key else { return }
        sent[hash]?.file.fail(file, at: now().timeIntervalSince1970)
        sent[hash]?.isHandedOver = false
        _ = save(sent, in: folder)
    }

    // MARK: Files

    private func isHere(_ sent: Sent, in folder: URL) -> Bool {
        FileManager.default.fileExists(atPath: folder.appending(path: sent.file.file).path)
    }

    /// The system lets go of it, and it stays here under another name: what the system says later about the old one isn't about this one.
    private func putBack(_ hash: String, _ sent: Sent, in folder: URL) -> Sent {
        link.takeBack(map: hash)
        let name = "\(UUID().uuidString).\(Self.kind)"
        try? FileManager.default.moveItem(
            at: folder.appending(path: sent.file.file), to: folder.appending(path: name))
        var new = sent
        (new.file.file, new.isHandedOver, new.times) = (name, false, max(0, sent.times - 1))
        return new
    }

    private func takeBack(_ hash: String, _ sent: Sent, in folder: URL) {
        if sent.isHandedOver { link.takeBack(map: hash) }
        try? FileManager.default.removeItem(at: folder.appending(path: sent.file.file))
    }

    private func takeBackAll(in folder: URL) {
        let sent = readSent(in: folder)
        guard !sent.isEmpty else { return }
        for (hash, one) in sent { takeBack(hash, one, in: folder) }
        _ = save([:], in: folder)
        removeFiles(except: [], in: folder)
    }

    private func readSent(in folder: URL) -> [String: Sent] {
        (try? Data(contentsOf: folder.appending(path: Self.sentFile)))
            .flatMap { try? JSONDecoder().decode([String: Sent].self, from: $0) } ?? [:]
    }

    private func save(_ sent: [String: Sent], in folder: URL) -> Bool {
        let file = folder.appending(path: Self.sentFile)
        if sent == readSent(in: folder) { return true }
        guard let data = try? JSONEncoder().encode(sent) else { return false }
        return (try? data.write(to: file, options: .atomic)) != nil
    }

    /// What the app was cut off with, before it could note it.
    private func removeFiles(except sent: some Sequence<Sent>, in folder: URL) {
        let kept = Set(sent.map(\.file.file))
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        for file in files where file.pathExtension == Self.kind && !kept.contains(file.lastPathComponent) {
            try? FileManager.default.removeItem(at: file)
        }
    }
}
