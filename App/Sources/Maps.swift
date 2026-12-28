import Foundation
import Network
import Observation
import TrailKit

/// What lies under the trails on a map: the maps of its regions that are on this iPhone, or the coarse one of the whole
/// state while there is none.
struct Ground: Hashable {
    /// One, or more for a route over the border between two regions.
    let maps: [RegionMap.Files]
    /// The coarse map lies under them, where the map of another region is missing.
    let hasGaps: Bool
    let overview: URL?
    /// All of Michigan, with every map there is over the coarse one.
    var isState = false

    /// The same for the same map, also after an update of the app has moved its files.
    var name: String {
        ((hasGaps ? [overview].compactMap(\.self) : []) + maps.map(\.basemap)).map(\.lastPathComponent).joined(
            separator: " ")
    }
}

/// The maps of the regions: which are on this iPhone, and those on their way.
@MainActor @Observable
final class Maps {
    enum State: Equatable {
        case none
        /// Bytes so far.
        case running(Int), waitsForWiFi(Int), waitsForConnection(Int), paused(Int)
        /// Another map comes first.
        case waitsForOthers(Int)
        case failed(String)
        /// It goes on by itself once the hike has ended.
        case waitsForHike
        case here
        /// It is here, and there is a newer one.
        case hasNewer
    }

    /// Every region, by name. Changes twice a second while a map is downloaded.
    private(set) var regions: [RegionMap] = []
    /// The maps on this iPhone. Only changes when one comes or goes, so that a screen with a map isn't drawn again for the
    /// progress of a download.
    private(set) var files: [Region.ID: RegionMap.Files] = [:]
    /// What went wrong when the hiker asked for something.
    private var problems: [Region.ID: LibraryProblem] = [:]
    let connection: Connection
    @ObservationIgnored private let library: Library
    @ObservationIgnored private var following: Task<Void, Never>?
    /// "Only on Wi-Fi" on its way to the library. What the hiker does after it waits for that: a map would otherwise go on
    /// with what was allowed before.
    @ObservationIgnored private var switching: Task<Void, Never>?
    /// Where a test can hold the switch on its way to the library.
    @ObservationIgnored private let beforeSwitching: @Sendable () async -> Void

    init(
        _ library: Library, connection: Connection, beforeSwitching: @escaping @Sendable () async -> Void = {}
    ) { (self.library, self.connection, self.beforeSwitching) = (library, connection, beforeSwitching) }

    /// Reads what there is, and then follows it.
    func follow() async {
        guard following == nil else { return }
        take(await library.regions())
        following = Task { [library] in
            for await regions in await library.changes() { self.take(regions) }
        }
    }

    private func take(_ regions: [RegionMap]) {
        let sorted = regions.sorted { $0.region.name < $1.region.name }
        if sorted != self.regions { self.regions = sorted }
        let files = Dictionary(uniqueKeysWithValues: regions.compactMap { map in map.files.map { (map.id, $0) } })
        if files != self.files { self.files = files }
    }

    // MARK: What there is

    func ground(for regions: some Sequence<Region.ID>, in edition: Edition) -> Ground {
        let regions = Set(regions).sorted()
        let maps = regions.compactMap { files[$0] }
        return Ground(maps: maps, hasGaps: maps.isEmpty || maps.count < regions.count, overview: edition.overview)
    }

    /// For the one map under all screens.
    func ground(of edition: Edition) -> Ground {
        Ground(
            maps: files.sorted { $0.key < $1.key }.map(\.value), hasGaps: true, overview: edition.overview,
            isState: true)
    }

    /// Those of `regions` whose map isn't on this iPhone.
    func missing(_ regions: some Sequence<Region.ID>) -> [RegionMap] {
        let missing = Set(regions).filter { files[$0] == nil }
        return missing.isEmpty ? [] : self.regions.filter { missing.contains($0.id) }
    }

    /// How much room this iPhone has left, bytes. Nil when it doesn't say.
    static var bytesFree: Int? {
        let values = try? URL.homeDirectory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage.map(Int.init)
    }

    var bytesOnPhone: Int { regions.reduce(0) { $0 + $1.bytesOnPhone } }

    func state(of map: RegionMap) -> State {
        if let problem = problems[map.id] { return .failed(problem.localizedDescription) }
        switch map.download {
        case .running(let bytes):
            return switch connection.kind {
            case .none: .waitsForConnection(bytes)
            case .cellular where !map.usesCellular: .waitsForWiFi(bytes)
            default: .running(bytes)
            }
        case .waitsForOthers(let bytes): return .waitsForOthers(bytes)
        case .paused(let bytes): return .paused(bytes)
        case .failed(let problem, _): return .failed(problem.localizedDescription)
        case .waitsForHike: return .waitsForHike
        case nil: return map.files == nil ? .none : map.hasNewer ? .hasNewer : .here
        }
    }

    // MARK: What the hiker does

    /// "Only on Wi-Fi". Whoever turns it off doesn't have to say it again for each map.
    static let onlyOnWiFi = Setting<Bool>("onlyOnWiFi") { true }
    /// "Keep them up to date".
    static let keepsNew = Setting<Bool>("keepsMapsNew") { true }

    /// Also goes on with one that was paused, and tries again one that failed.
    func get(_ map: RegionMap, onCellular: Bool = false) {
        let id = map.id
        // What it was allowed before only the library knows for sure: `map` can be from before the switch was turned.
        let onCellular = onCellular || !Self.onlyOnWiFi.value ? true : nil
        act(on: id) { library throws(LibraryProblem) in try await library.getMap(of: id, onCellular: onCellular) }
    }

    /// Only the height lines, for a map that is here without them.
    func getLines(of map: RegionMap) {
        let (id, onCellular) = (map.id, !Self.onlyOnWiFi.value)
        act(on: id) { library throws(LibraryProblem) in
            try await library.getContours(of: id, onCellular: onCellular)
        }
    }

    /// Every map that isn't here or on its way, one after the other.
    func getAll() { for map in regions where map.files == nil && map.download == nil { get(map) } }

    /// Also for the maps on their way. One that is paused or has failed goes on with it later.
    func set(onlyOnWiFi: Bool) {
        Self.onlyOnWiFi.value = onlyOnWiFi
        let tasks = regions.filter { $0.download != nil }.map { map in
            let id = map.id
            return act(on: id) { [beforeSwitching] library throws(LibraryProblem) in
                await beforeSwitching()
                try await library.setCellular(!onlyOnWiFi, for: id)
            }
        }
        switching = Task { [switching] in
            await switching?.value
            for task in tasks { await task.value }
        }
    }

    /// Gets the newer maps of the regions whose map is here, if the hiker lets it. Never during a hike.
    func renew() async {
        guard Self.keepsNew.value else { return }
        for map in await library.regions() where map.hasNewer && map.download == nil { get(map) }
    }

    func pause(_ map: RegionMap) {
        let id = map.id
        act(on: id) { library throws(LibraryProblem) in try await library.pauseMap(of: id) }
    }

    func cancel(_ map: RegionMap) {
        let id = map.id
        act(on: id) { library throws(LibraryProblem) in try await library.cancelMap(of: id) }
    }

    func delete(_ map: RegionMap) {
        let id = map.id
        act(on: id) { library throws(LibraryProblem) in try await library.deleteMap(of: id) }
    }

    @discardableResult
    private func act(
        on region: Region.ID, _ act: @escaping @Sendable (Library) async throws(LibraryProblem) -> Void
    ) -> Task<Void, Never> {
        problems[region] = nil
        return Task { [library, switching] in
            await switching?.value
            do throws(LibraryProblem) { try await act(library) } catch { problems[region] = error }
        }
    }
}

/// Whether this iPhone has a connection. It only asks iOS, and sends nothing.
@MainActor @Observable
final class Connection {
    enum Kind { case wifi, cellular, none }

    private(set) var kind = Kind.wifi
    @ObservationIgnored private var watching: Task<Void, Never>?

    init() {
        watching = Task { [weak self] in
            for await path in NWPathMonitor() {
                // A personal hotspot and Low Data Mode count too: iOS doesn't download a map over them unless told to.
                let isCostly = path.isExpensive || path.isConstrained
                self?.set(path.status != .satisfied ? .none : isCostly ? .cellular : .wifi)
            }
        }
    }

    #if DEBUG
        /// As the folder of a test says, in the same way as the library does.
        init(from folder: URL) {
            func has(_ name: String) -> Bool {
                FileManager.default.fileExists(atPath: folder.appending(path: name).path)
            }
            watching = Task { [weak self] in
                while !Task.isCancelled {
                    self?.set(has("offline") ? .none : has("cellular") ? .cellular : .wifi)
                    try? await Task.sleep(for: .milliseconds(200))
                }
            }
        }
    #endif

    private func set(_ kind: Kind) { if kind != self.kind { self.kind = kind } }
}
