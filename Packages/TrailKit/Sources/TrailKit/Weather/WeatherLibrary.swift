import Foundation

/// How the weather gets onto the phone and stays there.
///
/// It is always all of it, for the whole state: a small index and what has changed since the last time. The requests are the same for
/// everyone. The index is asked for without saying which one is here, as that would tell a little about the phone. It is 1 kB, and a
/// file that is here already isn't asked for again.
public actor WeatherLibrary {
    /// How looking for newer weather ended.
    public enum Update: Sendable {
        /// What the phone has is the newest, or so new that nobody was asked.
        case upToDate
        /// This is in use now.
        case new(Weather)
        /// There is a hike, and nobody asked for it. Nothing was requested.
        case waitsForHike
        /// The server has nothing to say right now. That happens for a moment whenever new weather is put there.
        case notNow
    }

    private let store: LibraryStore
    private let source: any AssetSource
    private let parts: Set<Weather.Part>
    private let now: @Sendable () -> Date
    private var current: Weather?
    /// These parts of it were damaged on the phone, so it does without them until they have come again.
    private var damaged: Set<Weather.Part> = []
    private var hasOpened = false
    private var isHiking = false
    private var lastAsked: Date?
    private var updating: Task<Update, any Error>?
    /// Someone waits for `updating` who asked for it.
    private var isAsked = false
    /// How many wait for it. For the tests.
    private(set) var waiting = 0

    /// Newer than this it isn't renewed by itself, s: new weather comes about once an hour.
    static let fresh = 40 * 60.0
    /// How long to wait before looking again without being asked, s.
    static let pause = 10 * 60.0

    init(
        store: LibraryStore, source: any AssetSource, parts: Set<Weather.Part> = Set(Weather.Part.allCases),
        now: @escaping @Sendable () -> Date = { .now }
    ) {
        (self.store, self.source, self.parts, self.now) = (store, source, parts, now)
    }

    // Not on the watch, as `WebSource` isn't there either.
    #if !os(watchOS)
        /// The weather of the app.
        ///
        /// - Parameters:
        ///   - root: A folder that nothing else uses. It is left out of backups.
        ///   - parts: What this device needs.
        public static func inApp(root: URL, parts: Set<Weather.Part> = Set(Weather.Part.allCases)) -> WeatherLibrary {
            let store = LibraryStore(root: root, bundle: nil, keys: SigningKey.builtIn)
            let source = WebSource(.foreground, base: WebSource.weather, index: WeatherIndex.name, parts: store.parts)
            return WeatherLibrary(store: store, source: source, parts: parts)
        }

        #if DEBUG
            /// For tests of the app: the weather from a folder, signed with a throwaway key. Not in the app that people get.
            public static func forTests(root: URL, from folder: URL, key: SigningKey) -> WeatherLibrary {
                let store = LibraryStore(root: root, bundle: nil, keys: [key])
                return WeatherLibrary(
                    store: store, source: FolderSource(folder: folder, parts: store.parts, index: WeatherIndex.name))
            }
        #endif
    #endif

    private var pointer: URL { store.root.appending(path: "weather.json") }

    // MARK: Opening

    /// What is in use. Nil before `open`, and when there is none yet.
    public var weather: Weather? { current }

    /// Opens what is on the phone, however old. Needs no connection.
    ///
    /// - Parameter isHiking: There is a hike to go on with, so nothing is fetched until `hikeEnded` unless someone asks.
    @discardableResult
    public func open(isHiking: Bool = false) -> Weather? {
        if isHiking { self.isHiking = true }
        guard !hasOpened else { return current }
        hasOpened = true
        if let signed = try? Data(contentsOf: pointer), let index = try? WeatherIndex(signed: signed, keys: store.keys)
        {
            // What is damaged comes again with the next update. The rest stays in use: a warning is as good as it was when the radar
            // can't be read. All of it is less than 1 MB, so reading it takes no time.
            let damaged = parts.filter { index.parts[$0].map { !store.isIntact($0.file) } ?? false }
            if damaged.isEmpty || damaged.count < files(of: index).count {
                // It is written only when newer weather has come. If nobody knows when that was, it is new.
                let cameAt = try? pointer.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
                current = try? Weather(index, parts: parts.subtracting(damaged), in: store, cameAt: cameAt ?? .now)
            }
            if current != nil { self.damaged = damaged }
        }
        cleanUp()
        return current
    }

    private func files(of index: WeatherIndex, without damaged: Set<Weather.Part> = []) -> [AppFile] {
        Weather.Part.allCases.filter(parts.subtracting(damaged).contains).compactMap { index.parts[$0]?.file }
    }

    /// Files that are open stay readable for whoever still has them.
    private func cleanUp() {
        try? store.removeFiles(except: current.map { files(of: $0.index, without: damaged) } ?? [])
        try? store.removeParts(except: [])
    }

    // MARK: Renewing

    /// Gets newer weather for the whole state. If anything goes wrong, all stays as it was.
    ///
    /// - Parameter asked: The hiker wants it now. Without that nothing is requested during a hike, or when what is here is new
    ///   enough.
    public func update(asked: Bool = false) async throws(LibraryProblem) -> Update {
        open()
        // Nobody can join one that a hike has stopped, and until it has ended it still has the files.
        while let task = updating, task.isCancelled {
            _ = await task.result
            if updating == task { updating = nil }
        }
        if !asked {
            if isHiking { return .waitsForHike }
            let now = now()
            func isWithin(_ limit: TimeInterval, _ date: Date?) -> Bool {
                date.map { (0..<limit).contains(now.timeIntervalSince($0)) } ?? false
            }
            // One that is under way is worth waiting for.
            let isFresh = damaged.isEmpty && isWithin(Self.fresh, current?.published)
            if updating == nil, isFresh || isWithin(Self.pause, lastAsked) {
                return .upToDate
            }
        }
        let task: Task<Update, any Error>
        if let updating {
            task = updating
        } else {
            task = Task { try await self.getUpdate() }
            (updating, isAsked) = (task, false)
        }
        if asked { isAsked = true }
        waiting += 1
        defer {
            waiting -= 1
            if updating == task { updating = nil }
        }
        do {
            return try await task.value
        } catch {
            if !asked, isHiking, task.isCancelled { return .waitsForHike }
            throw LibraryProblem(error)
        }
    }

    private func getUpdate() async throws -> Update {
        let signed: Data
        do { signed = try await source.index() } catch LibraryProblem.missing { return .notNow }
        lastAsked = now()
        let index = try WeatherIndex(signed: signed, keys: store.keys)
        if let current {
            guard index.edition >= current.number else { throw LibraryProblem.older }
            guard index.edition > current.number || !damaged.isEmpty else { return .upToDate }
        }
        let missing = files(of: index).filter { !store.isIntact($0) }.map {
            FileFetch(file: $0, owner: "weather", pieceSize: store.pieceSize)
        }
        try FreeSpace().check(for: missing.reduce(0) { $0 + $1.file.bytes }, keeping: FreeSpace.kept, at: store.root)
        try store.prepare()
        // One that has changed on the phone would be taken for the right one, as it is as long.
        for fetch in missing { try store.removeFile(fetch.file) }
        try await withThrowingTaskGroup { [store, source] group in
            for fetch in missing { group.addTask { try await fetch.run(in: store, from: source) { _ in } } }
            try await group.waitForAll()
        }
        let weather = try await Self.read(index, parts, in: store)
        try Task.checkCancellation()
        try store.disk.write(index.signed, to: pointer)
        (current, damaged) = (weather, [])
        cleanUp()
        return .new(weather)
    }

    @concurrent
    private static func read(
        _ index: WeatherIndex, _ parts: Set<Weather.Part>, in store: LibraryStore
    ) async throws -> Weather {
        let weather = try Weather(index, parts: parts, in: store)
        try weather.check()
        return weather
    }

    // MARK: Hikes

    /// From now on nothing is fetched unless the hiker asks. What is on its way without that stops.
    public func hikeBegan() {
        isHiking = true
        if !isAsked { updating?.cancel() }
    }
    public func hikeEnded() { isHiking = false }
}
