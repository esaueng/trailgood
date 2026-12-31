import Foundation
import Synchronization

/// What the hiker has decided about cellular for all maps, as it is now.
public struct CellularRule: Sendable, Equatable {
    /// The switch.
    public var onlyOnWiFi: Bool
    /// How often it was turned on. With that, "Use cellular now" ends by itself: it is for the time until the next turn.
    public var timesTurnedOn: Int

    public init(onlyOnWiFi: Bool = true, timesTurnedOn: Int = 0) {
        (self.onlyOnWiFi, self.timesTurnedOn) = (onlyOnWiFi, timesTurnedOn)
    }

    /// - Parameter saidAt: `timesTurnedOn` when the hiker said "Use cellular now" for a map. Nil when they haven't.
    func letsUse(saidAt: Int?) -> Bool { !onlyOnWiFi || saidAt == timesTurnedOn }
}

/// The trails of the whole state and the maps of the regions the hiker has chosen, and how both get onto the phone.
///
/// The trails and their closures always come for the whole state, so nobody can tell from that where someone hikes. A map
/// is only downloaded, or replaced by a newer one, when the app asks for it. During a hike nothing changes under it, and
/// nothing is fetched: a map on its way goes on by itself after it.
///
/// Whatever is read before an `await` can be different after it. So what is decided there is looked up again behind it, and
/// the disk and what is in memory change together, with no `await` between them.
public actor Library {
    /// How looking for newer trails and closures ended.
    public enum Update: Sendable {
        /// What the phone has is the newest.
        case upToDate
        /// This is in use now.
        case new(Edition)
        /// There is a newer one on the phone. It is used once the hike has ended.
        case waitsForHike
        /// The server has nothing to say right now, or there is a hike. The first happens for a moment whenever a new edition
        /// is put there, so it is no reason to tell anyone: ask again later.
        case notNow
    }

    /// The maps the hike under way needs.
    private enum Hold {
        /// Not known yet: the app has just opened and there is a hike to go on with.
        case all
        case maps(Set<Region.ID>)

        func has(_ region: Region.ID) -> Bool { if case .maps(let maps) = self { maps.contains(region) } else { true } }
    }

    private struct Job {
        var id = UUID()
        var received = Received()
        /// The files it gets. A newer edition can name others by now.
        var fetches: [FileFetch] = []
        let cellular: Cellular
        var task: Task<Void, Never>?
    }

    /// What the requests of one download may use. Never kept: each asks at the moment it is made.
    private final class Cellular: Sendable {
        private let holds: @Sendable () -> Bool
        /// What the requests so far were told.
        private let told = Mutex<Set<Bool>>([])

        init(_ holds: @escaping @Sendable () -> Bool) { self.holds = holds }

        func mayBeUsed() -> Bool {
            told.withLock { told in
                let may = holds()
                told.insert(may)
                return may
            }
        }

        /// A request was told something else than what holds now.
        var isOutdated: Bool { told.withLock { $0.contains(!holds()) } }
    }

    private final class Received: Sendable {
        private let files = Mutex<[AppFile: Int]>([:])
        var bytes: Int { files.withLock { $0.values.reduce(0, +) } }
        func set(_ bytes: Int, for file: AppFile) { files.withLock { $0[file] = bytes } }
        func forget() { files.withLock { $0 = [:] } }
    }

    private let store: LibraryStore
    private let quick: any AssetSource
    private let slow: any AssetSource
    private let space: FreeSpace
    let rule: @Sendable () -> CellularRule
    /// Where a test can hold a deletion that has waited for the download to stop.
    private let beforeDeleting: @Sendable () async -> Void

    /// Whoever changes it, `editions` tells the screens.
    private var current: Edition? {
        didSet {
            guard let current, current.number != oldValue?.number else { return }
            for follower in followers.values { follower.yield(current) }
        }
    }
    /// Newer, whole, and waiting for the hike to end.
    private var next: Edition?
    private var hold: Hold?
    private var maps: [Region.ID: LibraryStore.Map] = [:]
    private var downloads: [Region.ID: LibraryStore.Download] = [:]
    private var jobs: [Region.ID: Job] = [:]
    /// The maps on their way as they were asked for, those from before the app was closed first.
    private var order: [Region.ID] = []
    /// Then one map comes after the other, so that the first is there soon. See `appIsInFront`.
    private var isInFront = true
    /// The end of the downloads that a hike has stopped. The next ones wait for that.
    private var stopping: Task<Void, Never>?
    /// On the watch: the note that the edition in use is being used, from opening it until it was on the screen.
    private var using: StepNotes.Step?
    /// It came from the iPhone since the app was opened.
    private var isNew = false
    /// How often the map of a region was asked for.
    private var requests: [Region.ID: Int] = [:]
    /// Maps that are here, whole, until they are in use.
    private var finished: [Region.ID: LibraryStore.Map] = [:]
    private var problems: [Region.ID: LibraryProblem] = [:]
    private var updating: Task<Update, any Error>?
    private var unpacking: Task<Update, Never>?
    private var listeners: [UUID: AsyncStream<[RegionMap]>.Continuation] = [:]
    private var followers: [UUID: AsyncStream<Edition>.Continuation] = [:]
    private var ticker: Task<Void, Never>?
    /// The map for the watch that is on its way, also from before the app was closed, when nobody has asked for it again yet.
    private var forWatch: (fetch: FileFetch, id: UUID?, task: Task<Void, any Error>?)?

    /// - Parameters:
    ///   - quick: Gets the trails while the app is open.
    ///   - slow: Gets the maps, also while the app is closed.
    ///   - rule: What holds now. Whoever changes it calls `cellularChanged` after that.
    init(
        store: LibraryStore, quick: any AssetSource, slow: any AssetSource, space: FreeSpace = FreeSpace(),
        rule: @escaping @Sendable () -> CellularRule = { CellularRule() },
        beforeDeleting: @escaping @Sendable () async -> Void = {}
    ) {
        (self.store, self.quick, self.slow, self.space) = (store, quick, slow, space)
        (self.rule, self.beforeDeleting) = (rule, beforeDeleting)
    }

    /// What the watch leaves aside. Nil on the iPhone.
    public nonisolated var notes: StepNotes? { store.notes }

    // MARK: Opening

    /// Opens the newest edition that is whole: one downloaded before, or the one in the app. To be called once, before
    /// anything else. Needs no connection.
    ///
    /// - Parameter isHiking: There is a hike to go on with. Then the edition stays the one it was, and no map changes,
    ///   until `hikeEnded`.
    public func open(isHiking: Bool) async throws -> Edition {
        if let current { return current }
        if isHiking { hold = .all }
        store.notes?.app(isHiking: isHiking)
        // On a full phone nothing can be changed, but all that is there can still be used.
        try? store.prepare()
        if !isHiking, let index = store.tried(.next) {
            let step = store.begin(.open, index.edition)
            if (try? Edition(index, in: store).check()) != nil {
                keepBefore(store.tried(.edition))
                try? store.useNext()
            } else {
                try? store.remove(.next)
            }
            step?.end()
        }
        let edition = try openEdition()
        current = edition
        if isHiking, let index = store.tried(.next), index.edition > edition.number {
            // The hike doesn't need it, so here one time is enough.
            let step = store.begin(.open, index.edition)
            next = try? Edition(index, in: store)
            step?.end()
        }
        maps = store.readMaps().filter { id, map in
            edition.region(id) != nil && [map.basemap, map.terrain].allSatisfy { store.url(of: $0) != nil }
        }.mapValues { map in
            // The map is good without its height lines.
            var map = map
            if let contours = map.contours, store.url(of: contours) == nil { map.contours = nil }
            return map
        }
        downloads = store.readDownloads().filter { id, download in
            newest?.region(id) != nil && (download.onlyContours != true || maps[id] != nil)
        }
        if let file = store.readForWatch(), edition.watchMaps.contains(where: { $0.file == file }) {
            forWatch = (watchFetch(file), nil, nil)
        }
        cleanUp()
        if hold == nil {
            // What the hiker allows can have changed since, and a map that waits for its turn asks for nothing yet. The one for the
            // watch always stops: nobody knows here whether it may go on. Whoever asks for it again goes on with what has come.
            let wanted = downloads.keys.flatMap { region in
                fetches(of: region).map { ($0.key, usesCellular(region)) }
            }
            await slow.stop(except: Dictionary(wanted) { first, _ in first })
        } else {
            // Of what iOS has gone on with, a hike stops all, and before the hike goes on.
            stopAll()
            await stopping?.value
        }
        order = downloads.keys.sorted()
        startNext()
        // A newer one can be in use since iOS was asked.
        return current ?? edition
    }

    /// The edition in use, or the one in the app when that is newer or the other is damaged.
    private func openEdition() throws(LibraryProblem) -> Edition {
        // What was in use before is only there on the watch, and only until this one was on the screen.
        let before = store.notes == nil ? nil : store.tried(.before, needsTwo: hold != nil)
        var indexes = [store.tried(.edition, needsTwo: hold != nil), before, store.bundledIndex].compactMap(\.self)
        // A new version of the app can come with a newer edition, but not in the middle of a hike.
        if hold == nil { indexes.sort { $0.edition > $1.edition } }
        for index in indexes {
            // During a hike it takes two: on another edition the hike may not go on.
            let step = store.begin(.open, index.edition, needsTwo: hold != nil)
            try? store.removeDamaged(of: index)
            if let edition = try? Edition(index, in: store), store.isWhole(index) {
                using = step
                if index.edition == before?.edition {
                    // It is what is in use now, and not only until something else was on the screen.
                    if (try? store.set(.edition, to: index)) != nil { try? store.remove(.before) }
                }
                return edition
            }
            step?.end()
        }
        throw .nothing
    }

    /// On the watch the edition in use stays there until the next one was on the screen, as that could stop the app.
    private func keepBefore(_ index: AppIndex?) {
        guard store.notes != nil, let index, index.edition != store.bundledIndex?.edition else { return }
        try? store.set(.before, to: index)
    }

    // MARK: On the screen of the watch

    /// The edition in use is about to be shown. Until `wasShown` it is what stops the app, if anything does.
    /// - Parameter edition: Which one that is on the screen. A newer one can be in use already, and is shown in a moment.
    public func willBeShown(_ edition: Int) {
        guard let current, current.number == edition, using == nil else { return }
        using = store.begin(.show, current.number, needsTwo: hold != nil)
    }

    /// The note that all its trails are gone through for a list of them. Nil for the edition in the app.
    public func willBeSorted(_ edition: Edition) -> StepNotes.Step? {
        store.begin(.sort, edition.number, needsTwo: hold != nil)
    }

    /// - Parameters:
    ///   - edition: Which one was on the screen. That says nothing about a newer one that has taken its place meanwhile.
    ///   - isSure: The hiker has seen it for a moment. Else the app only went to the background.
    public func wasShown(_ edition: Int, isSure: Bool) {
        guard let current, current.number == edition else { return }
        using?.end()
        using = nil
        guard isSure, let notes = store.notes else { return }
        // Its files go the next time the app opens.
        try? store.remove(.before)
        let (isNew, number) = (isNew, current.number)
        notes.forget { $0.kind == .parcel && isNew || $0.edition.map { $0 <= number } ?? false }
    }

    /// Removes what nothing points to any more. Only when the app opens, as a screen can still show an older edition or map
    /// until then. When it fails, the next time does it.
    private func cleanUp() {
        guard let current else { return }
        let fetching = store.index(.fetching)
        // The files of the edition in the app are there, and needn't be here too, but for a hike that goes on.
        let isBundled = hold == nil && store.bundledIndex?.edition == current.number
        if hold == nil { forgetOldEdition() }
        if let fetching, fetching.edition <= latest?.number ?? 0 { try? store.remove(.fetching) }
        let before = store.notes == nil ? nil : store.index(.before)
        let used =
            [isBundled ? nil : current.index, store.index(.next), before, fetching].compactMap(\.self).flatMap(
                store.files)
            + maps.values.flatMap(\.files) + mapFetches.map(\.file)
        try? store.removeFiles(except: used)
        try? store.removeParts(except: mapFetches + (fetching.map(store.files)?.map(stateFetch) ?? []))
    }

    /// The files of all maps the hiker has asked for, and those still on their way. The one for the watch too.
    private var mapFetches: [FileFetch] {
        downloads.keys.flatMap(fetches) + jobs.values.flatMap(\.fetches) + [forWatch?.fetch].compactMap(\.self)
    }

    /// The map of a region as it is once what was asked for has come. Nil when the region isn't there any more.
    private func wanted(of region: Region.ID) -> LibraryStore.Map? {
        guard var wanted = newest?.region(region)?.map else { return nil }
        guard let here = maps[region] else { return wanted }
        // An edition can be without them. Those that are here stay then.
        wanted.contours = wanted.contours ?? here.contours
        if downloads[region]?.onlyContours == true { (wanted.basemap, wanted.terrain) = (here.basemap, here.terrain) }
        return wanted
    }

    /// What there is to get for that. Files that didn't change stay.
    private func fetches(of region: Region.ID) -> [FileFetch] {
        let here = maps[region]?.files ?? []
        return (wanted(of: region)?.files ?? []).filter { !here.contains($0) }.map {
            FileFetch(file: $0, owner: region, pieceSize: store.pieceSize)
        }
    }

    private func stateFetch(_ file: AppFile) -> FileFetch {
        FileFetch(file: file, owner: "state", pieceSize: store.pieceSize)
    }

    // MARK: Trails and closures

    /// The edition in use. Nil before `open`.
    public var edition: Edition? { current }
    /// The one that knows the newest files. During a hike that is the one the hike uses.
    var newest: Edition? { hold == nil ? latest : current }
    /// The newest on the phone, also when it waits for the hike to end.
    private var latest: Edition? { next ?? current }

    /// Looks for newer trails and closures and gets them, always for the whole state. If anything goes wrong, all stays as
    /// it was. What has come so far is kept for the next time. Does nothing during a hike, whoever asks.
    public func update() async throws(LibraryProblem) -> Update {
        guard hold == nil else { return .notNow }
        let task: Task<Update, any Error>
        if let updating {
            task = updating
        } else {
            task = Task { try await self.getUpdate() }
            updating = task
        }
        defer { if updating == task { updating = nil } }
        do { return try await task.value } catch {
            // A hike has begun.
            if task.isCancelled { return .notNow }
            throw LibraryProblem(error)
        }
    }

    /// When a hike begins at its very last moment, the newer edition waits for the end of that. Only tests call it directly.
    func getUpdate() async throws -> Update {
        // A hike can have begun before this did.
        try Task.checkCancellation()
        guard latest != nil else { throw LibraryProblem.nothing }
        let signed: Data
        do { signed = try await quick.index() } catch LibraryProblem.missing { return .notNow }
        let index = try AppIndex(signed: signed, keys: store.keys)
        guard let held = latest else { throw LibraryProblem.nothing }
        guard index.edition >= held.number else { throw LibraryProblem.older }
        guard index.edition > held.number else { return try useNext() ?? .upToDate }
        let missing = store.files(of: index).filter { store.url(of: $0) == nil }.map(stateFetch)
        try space.check(
            for: missing.reduce(0) { $0 + $1.file.bytes - $1.received(in: store) }, keeping: FreeSpace.keptForTrails,
            at: store.root)
        try store.prepare()
        try store.set(.fetching, to: index)
        try await withThrowingTaskGroup { [store, quick] group in
            for fetch in missing { group.addTask { try await fetch.run(in: store, from: quick) { _ in } } }
            try await group.waitForAll()
        }
        let edition = try await Self.read(index, in: store)
        // The hike can have ended meanwhile, and the edition that waited is in use, or a newer one that came with the app.
        // From here on nothing comes between.
        guard let held = latest, edition.number > held.number else {
            try? store.remove(.fetching)
            return .upToDate
        }
        try store.set(.next, to: index)
        next = edition
        try? store.remove(.fetching)
        return try useNext() ?? .upToDate
    }

    /// All files are here. Reads them all once. Doesn't change which edition is the next one: that is for the library.
    @concurrent
    private static func read(_ index: AppIndex, in store: LibraryStore) async throws -> Edition {
        try store.keepCopies(of: index)
        let edition = try Edition(index, in: store)
        try edition.check()
        return edition
    }

    /// Nil when there is no newer edition on the phone. Where the disk is too full to change to it, the one in use stays
    /// that for everything, the maps too. The newer one is still on the disk, for the next update or when the app opens.
    private func useNext() throws -> Update? {
        guard let edition = next else { return nil }
        guard hold == nil else { return .waitsForHike }
        defer { publish() }
        next = nil
        keepBefore(current?.index)
        try store.useNext()
        using?.end()
        using = store.begin(.show, edition.number)
        (current, isNew) = (edition, true)
        return .new(edition)
    }

    /// Removes what says that an edition from before is in use. Else a hike that finds no room to keep its own would go on
    /// with that one. A full disk still allows it.
    private func forgetOldEdition() {
        guard let current, let old = store.index(.edition) else { return }
        // The one in the app needs it only during a hike.
        let isBundled = hold == nil && store.bundledIndex?.edition == current.number
        if old.edition != current.number || isBundled { try? store.remove(.edition) }
    }

    // MARK: From the phone to the watch

    /// To be called right where the system hands over a parcel, as it removes that right after. `unpackParcels` does the
    /// rest, now or the next time the app opens.
    /// - Parameter edition: What is in it, as the phone says. Nil from an older app there.
    public nonisolated func keep(parcel: URL, of edition: Int? = nil) throws {
        try store.keep(parcel: parcel, of: edition)
    }

    /// What this device has of the trails, for the phone to know what to send. Nil before `open`, and during a hike: then
    /// it asks for nothing.
    public var word: EditionWord? {
        guard hold == nil else { return nil }
        return newest.map { EditionWord(edition: $0.number, files: store.held(of: $0.index)) }
    }

    /// Takes in what the phone has sent, if that is newer. When anything is missing or wrong, all stays as it was, and the
    /// phone learns from the next `word` what is still to be sent. During a hike the parcels wait: nothing changes under
    /// it, and it needs the watch more.
    public func unpackParcels() async -> Update {
        while let unpacking {
            let update = await unpacking.value
            // One that a hike has stopped says nothing about now.
            if !unpacking.isCancelled { return update }
        }
        let task = Task {
            // Together with the last look at the parcels, so that one that comes now begins a new round.
            defer { unpacking = nil }
            return await unpackAll()
        }
        unpacking = task
        return await task.value
    }

    private func unpackAll() async -> Update {
        var seen: Set<URL> = []
        while newest != nil, hold == nil, let parcel = store.parcels().first(where: { !seen.contains($0) }) {
            seen.insert(parcel)
            if let edition = try? await Self.unpack(parcel, newerThan: latest?.number ?? 0, in: store, space),
                edition.number > latest?.number ?? 0, (try? store.set(.next, to: edition.index)) != nil
            {
                next = edition
            } else if Task.isCancelled {
                // A hike has begun. It is taken in after it.
                break
            }
            // Also when it was of no use: what is wrong with it stays wrong.
            try? store.disk.remove(parcel)
        }
        if hold != nil, !store.parcels().isEmpty { return .waitsForHike }
        return (try? useNext()) ?? .upToDate
    }

    /// Nil when it isn't newer. The phone has read every trail of these very files before it sent them, so here it is enough
    /// that they are the same files. Reading them all takes a watch long, and it can be in the background.
    @concurrent
    private static func unpack(
        _ url: URL, newerThan held: Int, in store: LibraryStore, _ space: FreeSpace
    ) async throws -> Edition? {
        let known = store.things(of: url)
        if let notes = store.notes, known.contains(where: notes.isAside) { return nil }
        let step = store.notes?.begin(.unpack, known)
        defer { step?.end() }
        let parcel = try EditionParcel(url)
        defer { parcel.close() }
        let index = try AppIndex(signed: parcel.index, keys: store.keys)
        guard index.edition > held, store.notes?.isAside(.edition(index.edition)) != true else { return nil }
        // From here on it is known what it is, also when it comes again in another file.
        step?.add(.edition(index.edition))
        try space.check(for: store.disk.size(of: url) ?? 0, keeping: FreeSpace.keptForTrails, at: store.root)
        try store.prepare()
        try store.unpack(parcel, of: index)
        // The phone has left out what the watch said it has, and that was only measured. What is wrong goes, and then the
        // next `word` asks for it.
        try store.removeDamaged(of: index)
        try store.keepCopies(of: index)
        return try Edition(index, in: store)
    }

    // MARK: Hikes

    /// From now on neither the edition nor a map changes, and nothing is fetched. `regions` are those whose map shows the
    /// hike.
    public func hikeBegan(in regions: Set<Region.ID>) {
        hold = .maps(regions)
        store.notes?.app(isHiking: true)
        // One that came right before the hike isn't blamed for what happens in it. `before.json` stays until it was shown.
        using?.end()
        using = nil
        updating?.cancel()
        unpacking?.cancel()
        stopAll()
        forgetOldEdition()
        keepEdition()
    }

    /// Until the hike has ended there can be a new version of the app, with another edition in it. The hike goes on with
    /// this one, so it can't be only in the app. `cleanUp` removes the files when the app opens without a hike.
    private func keepEdition() {
        guard let index = current?.index else { return }
        // Where there is no room for it, the hike goes on all the same.
        do {
            try space.check(
                for: store.notCopied(of: index).reduce(0) { $0 + $1.bytes }, keeping: FreeSpace.keptForTrails,
                at: store.root)
            try store.prepare()
            try store.keepCopies(of: index)
            if store.index(.edition)?.edition != index.edition { try store.set(.edition, to: index) }
        } catch {}
    }

    /// What has waited is used now. Gives the edition in use from now on.
    @discardableResult
    public func hikeEnded() -> Edition? {
        hold = nil
        store.notes?.app(isHiking: false)
        // A new version of the app can have brought a newer one.
        let bundled = store.bundledIndex.flatMap { index in
            index.edition > current?.number ?? 0 ? try? Edition(index, in: store) : nil
        }
        if let bundled, let waiting = next, bundled.number >= waiting.number {
            next = nil
            try? store.remove(.next)
        }
        // Without room for it another one is used, and it is tried again the next time.
        _ = try? useNext()
        if let bundled, bundled.number > current?.number ?? 0 { current = bundled }
        forgetOldEdition()
        goOn()
        publish()
        return current
    }

    // MARK: Maps

    /// Stops every download at once, with what has come so far. The hike doesn't wait until iOS has done that.
    private func stopAll() {
        let (before, tasks, watchTask) = (stopping, jobs.values.compactMap(\.task), forWatch?.task)
        for task in tasks { task.cancel() }
        watchTask?.cancel()
        jobs = [:]
        stopping = Task { [slow] in
            await before?.value
            for task in tasks { await task.value }
            _ = await watchTask?.result
            // Also those from before the app was closed, which nobody has asked for again yet.
            await slow.stop(except: [:])
        }
        publish()
    }

    /// Gets the map of a region, or a newer one, and goes on with one that was paused. It goes on by itself after a bad
    /// signal and after the app was closed. During a hike it only begins after that, and while another map comes, after
    /// that one.
    ///
    /// - Parameter cellularSaidAt: `CellularRule.timesTurnedOn` when the hiker said "Use cellular now" for this map. Nil when
    ///   they haven't now. What they said before still counts until the switch is turned on.
    public func getMap(of region: Region.ID, cellularSaidAt: Int? = nil) async throws(LibraryProblem) {
        try await get(region, cellularSaidAt: cellularSaidAt, onlyContours: false)
    }

    /// Gets only the height lines of a map that is here, however old that is. Else the same as `getMap`.
    public func getContours(of region: Region.ID) async throws(LibraryProblem) {
        guard maps[region] != nil, newest?.region(region)?.contours != nil else { throw .noRegion }
        try await get(region, cellularSaidAt: nil, onlyContours: true)
    }

    private func get(
        _ region: Region.ID, cellularSaidAt: Int?, onlyContours: Bool
    ) async throws(LibraryProblem) {
        guard newest?.region(region) != nil else { throw .noRegion }
        requests[region, default: 0] += 1
        if !order.contains(region) { order.append(region) }
        // One that was asked for already goes on as what it was.
        let onlyContours = downloads[region].map { $0.onlyContours == true } ?? onlyContours
        let saidAt = cellularSaidAt ?? downloads[region]?.cellularSaidAt
        let download = LibraryStore.Download(cellularSaidAt: saidAt, onlyContours: onlyContours ? true : nil)
        if downloads[region] == download, jobs[region] != nil || hold != nil { return }
        try set(download, for: region)
        await stop(region)
        // Something else can have been decided meanwhile.
        if downloads[region] == download { start(region) }
        publish()
    }

    /// To be called after "Only on Wi-Fi" was turned. Each request asks what holds when it is made, so only those that were
    /// made before go on as they were: their downloads stop, and start again. Nothing here depends on how often or in which
    /// order this is called.
    public func cellularChanged() async {
        let outdated = jobs.filter(\.value.cellular.isOutdated)
        for job in outdated.values { job.task?.cancel() }
        // Those of a map that waits for its turn. They are made again then.
        await slow.stopUnwaited()
        for job in outdated.values { await job.task?.value }
        // Something else can have been decided meanwhile.
        for region in order where outdated[region] != nil && downloads[region]?.isPaused == false { start(region) }
        publish()
    }

    /// Keeps what has come so far.
    public func pauseMap(of region: Region.ID) async throws(LibraryProblem) {
        guard var download = downloads[region] else { return }
        download.isPaused = true
        try set(download, for: region)
        await stop(region)
        startNext()
        publish()
    }

    /// Stops the download and removes what has come so far. A map that was there before stays.
    public func cancelMap(of region: Region.ID) async throws(LibraryProblem) {
        guard downloads[region] != nil else { return }
        try set(nil, for: region)
        await stop(region)
        cleanUpMap()
        startNext()
        publish()
    }

    /// Removes the map of a region and stops its download. Its trails stay: they are there for the whole state.
    public func deleteMap(of region: Region.ID) async throws(LibraryProblem) {
        guard !isInUse(region) else { throw .inUse }
        let request = requests[region]
        try await cancelMap(of: region)
        await beforeDeleting()
        // While the download stopped, a hike can have begun, or the hiker wants the map after all.
        guard !isInUse(region) else { throw .inUse }
        guard requests[region] == request, let map = maps[region] else { return }
        var others = maps
        others[region] = nil
        do { try store.save(others) } catch { throw LibraryProblem(error) }
        maps = others
        // Right away, as this is what the hiker wants. If it fails, the next launch does it.
        for file in map.files where !others.values.contains(where: { $0.files.contains(file) }) {
            try? store.removeFile(file)
        }
        publish()
    }

    /// Takes in a map that an earlier version of the app has unpacked, so that whoever had it needn't get it again. Leaves
    /// the files where they are. Does nothing when there is a map already, and throws during a hike.
    public func takeOver(
        basemap: URL, terrain: URL, contours: URL? = nil, as region: Region.ID
    ) async throws(LibraryProblem) {
        guard maps[region] == nil, newest?.region(region) != nil else { return }
        guard hold == nil else { throw .inUse }
        do {
            let map = try await Self.copy(basemap: basemap, terrain: terrain, contours: contours, of: region, to: store)
            // One can have come meanwhile.
            guard maps[region] == nil else { return }
            guard hold == nil else { throw LibraryProblem.inUse }
            var changed = maps
            changed[region] = map
            try store.save(changed)
            maps = changed
        } catch { throw LibraryProblem(error) }
        publish()
    }

    @concurrent
    private static func copy(
        basemap: URL, terrain: URL, contours: URL?, of region: Region.ID, to store: LibraryStore
    ) async throws -> LibraryStore.Map {
        func copy(_ url: URL, _ kind: String) throws -> AppFile {
            guard let bytes = store.disk.size(of: url), bytes > 0 else { throw LibraryProblem.damaged(kind) }
            let hash = try store.disk.sha256(of: url)
            let file = AppFile(name: "\(kind)-\(region)-\(hash.prefix(16)).pmtiles", bytes: bytes, sha256: hash)
            try store.addCopy(file, of: url)
            return file
        }
        return try LibraryStore.Map(
            basemap: copy(basemap, "basemap"), terrain: copy(terrain, "terrain"),
            contours: contours.map { try copy($0, "contours") })
    }

    private func isInUse(_ region: Region.ID) -> Bool { maps[region] != nil && hold?.has(region) == true }

    /// Tries again what has failed. Not during a hike.
    public func goOn() {
        problems = problems.filter { downloads[$0.key] == nil }
        startNext()
    }

    /// Starts what can come now, as it was asked for. One that has failed waits for `goOn`, so that it doesn't hold up the
    /// others.
    private func startNext() {
        for id in order where jobs[id] == nil && problems[id] == nil && !isBehindAnother(id) {
            if downloads[id]?.isPaused == false { start(id) }
        }
    }

    /// Another map comes first. One that waits for Wi-Fi doesn't hold up one that needn't.
    private func isBehindAnother(_ region: Region.ID) -> Bool {
        isInFront && jobs.keys.contains { $0 != region && usesCellular($0) == usesCellular(region) }
    }

    /// Whether a download may use cellular now.
    private func usesCellular(_ region: Region.ID) -> Bool {
        rule().letsUse(saidAt: downloads[region]?.cellularSaidAt)
    }

    /// To be called when the app comes to the front, and when it goes away. In front, only a few pieces of a map are under
    /// way at the same time, so that a pause costs little. When the app goes away, iOS gets all that is left to do of every
    /// map, as it doesn't let the app ask for more later. What has begun then goes on when the app comes back.
    public func appIsInFront(_ isInFront: Bool) {
        self.isInFront = isInFront
        slow.setMost(isInFront ? Self.piecesInFront : nil)
        if isInFront { goOn() } else { startNext() }
    }

    private static let piecesInFront = 3

    private func set(_ download: LibraryStore.Download?, for region: Region.ID) throws(LibraryProblem) {
        var changed = downloads
        changed[region] = download
        do { try store.save(changed) } catch { throw LibraryProblem(error) }
        downloads = changed
        if download == nil { order.removeAll { $0 == region } }
    }

    private func start(_ region: Region.ID) {
        guard hold == nil, jobs[region] == nil, !isBehindAnother(region) else { return }
        problems[region] = nil
        let saidAt = downloads[region]?.cellularSaidAt
        var job = Job(cellular: Cellular { [rule] in rule().letsUse(saidAt: saidAt) })
        let (id, received, cellular) = (job.id, job.received, job.cellular)
        job.task = Task { [stopping] in
            // Else it would be stopped too.
            await stopping?.value
            var problem: LibraryProblem?
            do { try await self.getFiles(of: region, received, cellular) } catch is CancellationError {} catch {
                problem = LibraryProblem(error)
            }
            self.ended(region, id, problem)
        }
        jobs[region] = job
        publish()
        tick()
    }

    /// Waits until nothing of the download goes on.
    private func stop(_ region: Region.ID) async {
        problems[region] = nil
        guard let job = jobs[region] else {
            await stopping?.value
            return
        }
        job.task?.cancel()
        await job.task?.value
    }

    private func ended(_ region: Region.ID, _ id: UUID, _ problem: LibraryProblem?) {
        guard let job = jobs[region], job.id == id else { return }
        jobs[region] = nil
        problems[region] = problem
        if problem == nil, job.task?.isCancelled == false { finish(region) }
        startNext()
        publish()
    }

    private func getFiles(of region: Region.ID, _ received: Received, _ cellular: Cellular) async throws {
        for isLast in [false, true] {
            guard let wanted = wanted(of: region) else { throw LibraryProblem.noRegion }
            let fetches = fetches(of: region)
            jobs[region]?.fetches = fetches
            received.forget()
            for fetch in fetches { received.set(fetch.received(in: store), for: fetch.file) }
            let missing = fetches.reduce(0) { $0 + $1.file.bytes } - received.bytes
            // The pieces of one file are put together while the other still comes.
            try space.check(
                for: missing + (missing > 0 ? store.pieceSize : 0), keeping: FreeSpace.kept, at: store.root)
            /// The server may have a newer one instead of what is missing.
            func isReplaced() async -> Bool {
                guard !isLast, hold == nil, (try? await update()) != nil else { return false }
                return self.fetches(of: region) != fetches
            }
            do {
                let problem = try await withThrowingTaskGroup(of: LibraryProblem?.self) { [store, slow] group in
                    for fetch in fetches {
                        // The map is good without its height lines, so they don't stop the rest.
                        let isExtra = fetches.count > 1 && fetch.file == wanted.contours
                        group.addTask {
                            do {
                                try await fetch.run(in: store, from: slow, mayUseCellular: cellular.mayBeUsed) {
                                    received.set($0, for: fetch.file)
                                }
                                return nil
                            } catch let problem as LibraryProblem where isExtra && problem.isOfTheFile {
                                return problem
                            }
                        }
                    }
                    return try await group.reduce(nil) { $0 ?? $1 }
                }
                var map = wanted
                if let problem {
                    if case .missing = problem, await isReplaced() { continue }
                    // They are still to get then. Those of the older map stay so long.
                    map.contours = maps[region]?.contours
                }
                // A newer map can have come out meanwhile. This one was asked for, and is whole.
                try Task.checkCancellation()
                finished[region] = map
                return
            } catch LibraryProblem.missing(let name) {
                guard await isReplaced() else { throw LibraryProblem.missing(name) }
            }
        }
    }

    /// All files are here. Never during a hike, which stops every download first.
    private func finish(_ region: Region.ID) {
        guard hold == nil, let map = finished[region] else { return }
        do {
            var changed = maps
            changed[region] = map
            try store.save(changed)
            (maps, finished[region]) = (changed, nil)
            // When this fails, the next launch finds all files there and only does this again.
            try set(nil, for: region)
        } catch {
            problems[region] = LibraryProblem(error)
        }
        cleanUpMap()
    }

    private func cleanUpMap() {
        let fetching = store.index(.fetching)
        try? store.removeParts(except: mapFetches + (fetching.map(store.files)?.map(stateFetch) ?? []))
    }

    // MARK: Maps for the watch

    private func watchFetch(_ file: AppFile) -> FileFetch {
        FileFetch(file: file, owner: FileFetch.watch, pieceSize: store.pieceSize)
    }

    /// Gets the map of a region for the watch, checks it and puts it at `place`. It never is among the files of the library: this phone
    /// has no use for it. Only one at a time, and only over Wi-Fi, whatever the hiker allows for their own maps: nobody waits for it. It goes on
    /// after the app was closed, once it is asked for again. During a hike it throws, and one on its way stops.
    ///
    /// Which one is asked for next is not decided here, as the server sees that. See `MapSender`.
    /// - Parameter hash: As the edition in use names it.
    public func getWatchMap(_ hash: String, to place: URL) async throws {
        guard hold == nil else { throw LibraryProblem.inUse }
        guard let file = newest?.watchMaps.first(where: { $0.file.sha256 == hash })?.file else {
            throw LibraryProblem.noRegion
        }
        await stopWatchMap(except: file)
        guard hold == nil, forWatch?.task == nil else { throw CancellationError() }
        let (fetch, id) = (watchFetch(file), UUID())
        let task = Task { [stopping] in
            await stopping?.value
            // The hiker waits for their own maps.
            while !self.jobs.isEmpty { try await Task.sleep(for: .seconds(1)) }
            // One of the library with the same bytes is no help: this is another copy.
            let missing = fetch.file.bytes - fetch.receivedPieces(in: store)
            // It is put together from its pieces while they are still there.
            try space.check(for: missing + store.pieceSize, keeping: FreeSpace.kept, at: store.root)
            let whole = try await fetch.get(in: store, from: slow, mayUseCellular: { false }) { _ in }
            try Task.checkCancellation()
            try store.disk.take(whole, to: place)
        }
        forWatch = (fetch, id, task)
        try? store.saveForWatch(file)
        let result = await withTaskCancellationHandler {
            await task.result
        } onCancel: {
            task.cancel()
        }
        if forWatch?.id == id {
            // What has come so far waits for the next time.
            forWatch = (fetch, nil, nil)
            if case .success = result { forgetWatchMap() }
        }
        do { try result.get() } catch is CancellationError { throw CancellationError() } catch {
            throw LibraryProblem(error)
        }
    }

    /// Nobody needs a map for the watch now. What has come of it goes too.
    public func stopWatchMap() async { await stopWatchMap(except: nil) }

    /// Waits until nothing of it goes on.
    private func stopWatchMap(except file: AppFile?) async {
        guard let before = forWatch else { return }
        before.task?.cancel()
        _ = await before.task?.result
        // Whoever has asked for that one can do this first.
        if forWatch?.id == before.id { forWatch = (before.fetch, nil, nil) }
        guard forWatch?.fetch == before.fetch, forWatch?.task == nil, before.fetch.file != file else { return }
        forgetWatchMap()
    }

    private func forgetWatchMap() {
        forWatch = nil
        try? store.saveForWatch(nil)
        cleanUpMap()
    }

    /// A map for the watch that has come whole while the app was closed is put away, or nobody asks for it.
    func settleWatchMap() async {
        for _ in 0..<1000 where !Task.isCancelled {
            guard let fetch = forWatch?.fetch, fetch.receivedPieces(in: store) >= fetch.file.bytes else { return }
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    // MARK: For the screens

    /// Every region and what there is of its map.
    public func regions() -> [RegionMap] { (newest?.regions ?? []).map(state) }

    public func map(of region: Region.ID) -> RegionMap? { newest?.region(region).map(state) }

    private func state(of region: Region) -> RegionMap {
        let (map, id) = (maps[region.id], region.id)
        var state = RegionMap(region: region)
        if let map, let basemap = store.url(of: map.basemap), let terrain = store.url(of: map.terrain) {
            state.files = RegionMap.Files(
                region: id, basemap: basemap, terrain: terrain, contours: map.contours.flatMap(store.url))
            state.bytesOnPhone = map.bytes
            // An edition that has lost its height lines is no reason to get the map again.
            state.hasNewer = region.map.files.contains { !map.files.contains($0) }
        }
        state.bytesToGet = fetches(of: id).reduce(0) { $0 + $1.file.bytes }
        guard let download = downloads[id] else { return state }
        (state.usesCellular, state.getsOnlyContours) = (usesCellular(id), download.onlyContours == true)
        func received() -> Int { fetches(of: id).reduce(0) { $0 + $1.received(in: store) } }
        state.download =
            if download.isPaused, jobs[id] == nil {
                .paused(received: received())
            } else if hold != nil {
                .waitsForHike
            } else if let job = jobs[id] {
                .running(received: job.received.bytes)
            } else if let problem = problems[id] {
                .failed(problem, received: received())
            } else if isBehindAnother(id) {
                .waitsForOthers(received: received())
            } else {
                .running(received: received())
            }
        return state
    }

    /// Every region now, and again whenever something about a map changes. While one is downloaded twice a second.
    public func changes() -> AsyncStream<[RegionMap]> {
        let (stream, listener) = AsyncStream.makeStream(of: [RegionMap].self, bufferingPolicy: .bufferingNewest(1))
        let id = UUID()
        listeners[id] = listener
        listener.onTermination = { _ in Task { await self.forget(id) } }
        listener.yield(regions())
        tick()
        return stream
    }

    /// The edition in use, and again each time another takes its place. That also happens without anyone asking for it, such
    /// as when a map is gone from the server and the library looks for a newer one.
    public func editions() -> AsyncStream<Edition> {
        let (stream, follower) = AsyncStream.makeStream(of: Edition.self, bufferingPolicy: .bufferingNewest(1))
        let id = UUID()
        followers[id] = follower
        follower.onTermination = { _ in Task { await self.forget(id) } }
        if let current { follower.yield(current) }
        return stream
    }

    private func forget(_ listener: UUID) { (listeners[listener], followers[listener]) = (nil, nil) }

    private func publish() {
        guard !listeners.isEmpty else { return }
        let regions = regions()
        for listener in listeners.values { listener.yield(regions) }
    }

    /// Only while there is something to see and someone who looks.
    private func tick() {
        guard ticker == nil, !jobs.isEmpty, !listeners.isEmpty else { return }
        ticker = Task {
            while !self.jobs.isEmpty, !self.listeners.isEmpty {
                try? await Task.sleep(for: .milliseconds(500))
                self.publish()
            }
            self.ticker = nil
        }
    }

    /// Waits until the downloads under way have ended, or the time is over that iOS gives the app when it has got files
    /// while that was closed.
    func settle() async {
        while !jobs.isEmpty, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(5)) }
    }
}

/// A region and what there is of its map.
public struct RegionMap: Sendable, Hashable, Identifiable {
    /// The files for MapLibre.
    public struct Files: Sendable, Hashable {
        public let region: Region.ID
        public let basemap: URL
        public let terrain: URL
        /// The height lines. Nil for a map from before there were any.
        public let contours: URL?
    }

    public enum Download: Sendable, Hashable {
        /// Bytes so far, of `bytesToGet`.
        case running(received: Int)
        /// Another map comes first.
        case waitsForOthers(received: Int)
        case paused(received: Int)
        case failed(LibraryProblem, received: Int)
        /// It goes on by itself once the hike has ended.
        case waitsForHike
    }

    public let region: Region
    /// Nil when the map isn't on this phone yet.
    public internal(set) var files: Files?
    public internal(set) var bytesOnPhone = 0
    /// What the download takes that is under way. Without one, what getting the map or a newer one would take: files that
    /// are here and didn't change don't come again.
    public internal(set) var bytesToGet = 0
    /// There is a newer map than the one on the phone. The library never gets it by itself: the app asks, if the hiker lets it.
    public internal(set) var hasNewer = false
    /// Nil when nothing was asked for.
    public internal(set) var download: Download?
    /// Only the height lines are on their way, for a map that is here.
    public internal(set) var getsOnlyContours = false
    /// The hiker doesn't want to wait for Wi-Fi with it.
    public internal(set) var usesCellular = false

    public var id: Region.ID { region.id }
    /// What the height lines take, while the map is here without them. Nil when there is nothing to get.
    public var contoursToGet: Int? { files != nil && files?.contours == nil ? region.contours?.bytes : nil }
}
