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

    init(_ library: Library, connection: Connection) { (self.library, self.connection) = (library, connection) }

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

    /// "Only on Wi-Fi". Whoever turns it off doesn't have to say it again for each map. The library reads it from any thread.
    nonisolated static let onlyOnWiFi = Setting<Bool>("onlyOnWiFi") { true }
    /// How often it was turned on.
    private nonisolated static let timesTurnedOn = Setting<Int>("onlyOnWiFiTimes") { 0 }
    /// Both as they are now, the switch first: whoever finds it on also finds that counted.
    nonisolated static var cellularRule: CellularRule {
        let onlyOnWiFi = onlyOnWiFi.value
        return CellularRule(onlyOnWiFi: onlyOnWiFi, timesTurnedOn: timesTurnedOn.value)
    }
    /// "Keep them up to date".
    static let keepsNew = Setting<Bool>("keepsMapsNew") { true }

    /// Also goes on with one that was paused, and tries again one that failed.
    ///
    /// - Parameter onCellular: "Use cellular now", for this one map.
    func get(_ map: RegionMap, onCellular: Bool = false) {
        // The count from now, and not from when the library hears of it: the switch can be turned on right after this.
        let (id, saidAt) = (map.id, onCellular ? Self.cellularRule.timesTurnedOn : nil)
        act(on: id) { library throws(LibraryProblem) in try await library.getMap(of: id, cellularSaidAt: saidAt) }
    }

    /// Only the height lines, for a map that is here without them.
    func getLines(of map: RegionMap) {
        let id = map.id
        act(on: id) { library throws(LibraryProblem) in try await library.getContours(of: id) }
    }

    /// Every map that isn't here or on its way, one after the other.
    func getAll() { for map in regions where map.files == nil && map.download == nil { get(map) } }

    /// Also for the maps on their way.
    @discardableResult
    func set(onlyOnWiFi: Bool) -> Task<Void, Never> {
        // Before the library is told, as it reads them whenever it asks for something. The count ends "Use cellular now".
        if onlyOnWiFi { Self.timesTurnedOn.value += 1 }
        Self.onlyOnWiFi.value = onlyOnWiFi
        return Task { [library] in await library.cellularChanged() }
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

    private func act(
        on region: Region.ID, _ act: @escaping @Sendable (Library) async throws(LibraryProblem) -> Void
    ) {
        problems[region] = nil
        Task { [library] in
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
