import CryptoKit
import Foundation
import Synchronization
import WaterKit

@testable import TrailKit

/// A small edition of two regions, signed with a key made for this run.
struct MadeUpEdition {
    static let secret = Curve25519.Signing.PrivateKey()
    static let key = SigningKey(id: "made-up", base64: secret.publicKey.rawRepresentation.base64EncodedString())!

    var number = 1
    var published = "2026-12-27T18:20:55Z"
    var format = 1
    /// By region, each with its hikes from west to east.
    var hikes = ["east": ["a", "b"], "west": ["c"]]
    /// The hikes that are closed. Of the others none is listed, but for "c", which the list leaves out.
    var closed: Set<String> = []
    /// By hike, the parts of it that are closed.
    var closedParts: [String: [[Coordinate]]] = [:]
    /// Changes the maps of a region.
    var maps = ["east": 1, "west": 1]
    var mapSize = 3000
    /// Changes the height lines of a region. Those that aren't in it have none, as all had at first.
    var contours: [String: Int] = [:]
    /// Changes the watch's map of a region. Those that aren't in it have none, as all had at first.
    var watch: [String: Int] = [:]
    /// What is in it, by region. Else it is only some text.
    var watchFiles: [String: Data] = [:]
    /// How long each hike is, m. At 2,000 each begins where the one before ends.
    var length = 1000.0
    /// Hikes with other trails than that, and those whose outline isn't quite their trail.
    var lines: [String: [Coordinate]] = [:]
    var outlines: [String: [Coordinate]] = [:]
    /// By hike. Without any, the files are as they were before there were heights.
    var heights: [String: String] = [:]
    /// By hike, why the land may be private. An empty text is one that the data has as `null`. Without any, the files are as
    /// they were before it said so.
    var land: [String: String] = [:]
    /// They are written in some other way than today.
    var hasOtherHeights = false
    var files: [String: Data] = [:]
    var index = Data()

    /// `change` can damage what is signed.
    static func make(
        _ change: (inout MadeUpEdition) -> Void = { _ in },
        payload changePayload: (inout [String: Any]) -> Void = { _ in }
    ) throws -> MadeUpEdition {
        var edition = MadeUpEdition()
        change(&edition)
        try edition.build(changePayload)
        return edition
    }

    private mutating func add(_ name: String, _ kind: String, _ data: Data) -> [String: Any] {
        let hash = SHA256.hash(data: data).hex
        let name = "\(name)-\(hash.prefix(16)).\(kind)"
        files[name] = data
        return ["name": name, "bytes": data.count, "sha256": hash]
    }

    private func line(_ id: String) -> [[Double]] {
        if let line = lines[id] { return line.map { [$0.longitude, $0.latitude] } }
        let east = Double(id.utf8.first ?? 0) * 2000 - 200_000
        return [at(east, 0), at(east + length / 2, 300), at(east + length, 0)].map { [$0.longitude, $0.latitude] }
    }

    private mutating func build(_ change: (inout [String: Any]) -> Void) throws {
        func json(_ value: Any) throws -> Data {
            try JSONSerialization.data(withJSONObject: value, options: .sortedKeys)
        }
        func zipped(_ value: Any) throws -> Data { try Gzip.compress(json(value)) }
        let land = land
        let common: (String) -> [String: Any] = { id in
            var common: [String: Any] = [
                "id": id, "name": "Hike \(id)", "place": "Somewhere", "shape": "one_way", "trail_miles": 0.7,
                "walk_miles": 0.7, "climb_ft": 100, "climb_back_ft": 40, "confidence": "unverified",
            ]
            if let why = land[id] { common["may_be_private"] = why.isEmpty ? NSNull() : why }
            return common
        }
        var payload: [String: Any] = ["format": format, "edition": number, "published": published]
        var catalog: [[String: Any]] = []
        var closures: [String: Any] = [:]
        var regions: [[String: Any]] = []
        for (region, ids) in hikes.sorted(by: { $0.key < $1.key }) {
            var features: [[String: Any]] = []
            for id in ids {
                let line = line(id)
                catalog.append(
                    common(id).merging([
                        "region": region, "point": line[1], "bbox": [0, 0, 0, 0],
                        "line": [polyline(outlines[id]?.map { [$0.longitude, $0.latitude] } ?? line)],
                    ]) { $1 })
                features.append([
                    "type": "Feature",
                    "properties": common(id).merging(["parking": [], "sources": ["DNR"], "issues": []]) { $1 },
                    "geometry": ["type": "MultiLineString", "coordinates": [line]],
                ])
                let isClosed = closed.contains(id)
                if let parts = closedParts[id] {
                    let lines = parts.map { $0.map { [$0.longitude, $0.latitude] } }
                    closures[id] = [
                        "access": [
                            "status": "partly_closed", "closed_miles": 0.1, "notes": [],
                            "as_of": "2026-12-27T16:39:31+00:00", "sections_placed": true, "reasons": ["Flooded"],
                        ],
                        "sections": [
                            ["kind": "closed", "status": "Closed", "note": "", "on_route": true, "lines": lines]
                        ],
                    ]
                    continue
                }
                if id != "c" || isClosed {
                    closures[id] = [
                        "access": [
                            "status": isClosed ? "closed" : "no_closure_listed", "closed_miles": isClosed ? 0.7 : 0,
                            "notes": [], "as_of": "2026-12-27T16:39:31+00:00",
                            "sections_placed": isClosed ? true : NSNull(), "reasons": isClosed ? ["Flooded"] : [],
                        ],
                        "sections": isClosed
                            ? [["kind": "closed", "status": "Closed", "note": "", "on_route": true, "lines": [line]]]
                            : [],
                    ]
                }
            }
            func map(_ kind: String) -> Data {
                Data((0..<mapSize).map { UInt8(truncatingIfNeeded: $0 * 7 + maps[region]! * 31 + kind.count) })
                    + Data("\(kind) \(region)".utf8)
            }
            var trails: [String: Any] = ["features": features]
            if !heights.isEmpty { trails["heights"] = heights.filter { ids.contains($0.key) } }
            if hasOtherHeights { trails["heights"] = ["a": ["later": 1]] }
            var about: [String: Any] = [
                "id": region, "name": region.capitalized, "counties": [region], "bbox": [-86, 44, -83, 46],
                "hikes": ids.count,
                "trails": add("trails-\(region)", "json.gz", try zipped(trails)),
                "basemap": add("basemap-\(region)", "pmtiles", map("basemap")),
                "terrain": add("terrain-\(region)", "pmtiles", map("terrain")),
            ]
            if let number = contours[region] {
                about["contours"] = add("contours-\(region)", "pmtiles", Data("contours \(region) \(number)".utf8))
            }
            if let number = watch[region] {
                let map = watchFiles[region] ?? Data("watch \(region) \(number)".utf8)
                about["watch"] = add("watch-\(region)", "pmtiles", map)
            }
            regions.append(about)
        }
        payload["catalog"] = add("catalog", "json.gz", try zipped(["hikes": catalog]))
        payload["closures"] = add(
            "closures", "json.gz",
            try zipped([
                "read": ["dnr_closures": "2026-12-27T16:39:31+00:00", "also_oakland": "2026-12-20T01:43:08+00:00"],
                "hikes": closures,
            ]))
        payload["attribution"] = add("attribution", "txt", Data("© Everyone".utf8))
        payload["overview"] = add("overview", "pmtiles", Data("coarse map".utf8))
        payload["regions"] = regions
        change(&payload)
        index = try Self.signed(json(payload))
    }

    static func signed(_ payload: Data, as id: String = "made-up", with secret: Curve25519.Signing.PrivateKey = secret)
        throws -> Data
    {
        try JSONSerialization.data(withJSONObject: [
            "payload": payload.base64EncodedString(),
            "signatures": [["key": id, "ed25519": try secret.signature(for: payload).base64EncodedString()]],
        ])
    }

    /// Without the maps of the regions, as it is in the app.
    func write(to folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try index.write(to: folder.appending(path: AppIndex.name))
        for (name, data) in files where !["basemap", "terrain", "contours", "watch"].contains(where: name.hasPrefix) {
            try data.write(to: folder.appending(path: name))
        }
    }

    func name(_ start: String) -> String { files.keys.first { $0.hasPrefix(start) }! }
}

/// As in the catalog: latitude first.
func polyline(_ line: [[Double]]) -> String {
    var (text, last) = ("", [0, 0])
    for point in line {
        for (i, degrees) in [point[1], point[0]].enumerated() {
            let value = Int((degrees * 1e5).rounded())
            var bits = value - last[i] < 0 ? ~((value - last[i]) << 1) : (value - last[i]) << 1
            last[i] = value
            while bits >= 0x20 {
                text.unicodeScalars.append(.init(UInt8(bits & 0x1F | 0x20) + 63))
                bits >>= 5
            }
            text.unicodeScalars.append(.init(UInt8(bits) + 63))
        }
    }
    return text
}

/// A server that does what a test tells it to.
final class MadeUpServer: AssetSource {
    struct State {
        var edition: MadeUpEdition
        var isOffline = false
        /// Files the server doesn't have.
        var missing: Set<String> = []
        /// Files that come damaged, and how often.
        var damaged: [String: Int] = [:]
        /// Files at which the connection breaks.
        var broken: Set<String> = []
        /// The connection breaks after this many pieces.
        var piecesLeft = Int.max
        /// Nothing comes until this is false.
        var isStuck = false
        /// Nor after this many pieces.
        var piecesUntilStuck = Int.max
        /// What is stuck doesn't notice at once that it was cancelled.
        var isDeaf = false
        /// iOS doesn't say yet what it still downloads.
        var isSlowToStop = false
        var asked: [String] = []
        /// What the hiker of the phone has decided about cellular.
        var rule = CellularRule()
        /// By piece, whether the request under way may use cellular.
        var underWay: [String: Bool] = [:]
        /// How often it was to stop what nobody waits for.
        var stopsOfUnwaited = 0
        /// How many requests were made.
        var requests = 0
        /// What was asked for over cellular although the switch was on all the while.
        var despiteTheSwitch: [String] = []
        /// How often it was asked for the index.
        var looks = 0
        /// The files iOS was last told to go on with. It stops all others.
        var goesOnWith: [String: Bool]?
    }
    let state: Mutex<State>
    let parts: URL

    init(_ edition: MadeUpEdition, parts: URL) {
        state = Mutex(State(edition: edition))
        self.parts = parts
    }

    func set(_ change: @Sendable (inout sending State) -> Void) { state.withLock { change(&$0) } }
    /// What was asked for since the last time, without the index.
    func asked() -> [String] {
        state.withLock { state in
            defer { state.asked = [] }
            return state.asked.sorted()
        }
    }

    func index() async throws -> Data {
        try state.withLock { state in
            state.looks += 1
            if state.isOffline { throw URLError(.notConnectedToInternet) }
            if state.missing.contains(AppIndex.name) { throw LibraryProblem.missing(AppIndex.name) }
            return state.edition.index
        }
    }

    func get(_ piece: AssetPiece, received: @escaping @Sendable (Int) -> Void) async throws {
        let before = state.withLock(\.rule)
        let onCellular = piece.mayUseCellular()
        state.withLock { state in
            state.requests += 1
            state.underWay[piece.key] = onCellular
            if onCellular, before.onlyOnWiFi, before == state.rule { state.despiteTheSwitch.append(piece.name) }
        }
        defer { state.withLock { $0.underWay[piece.key] = nil } }
        while state.withLock({ state in
            if state.isStuck || state.piecesUntilStuck <= 0 { return true }
            state.piecesUntilStuck -= 1
            return false
        }) {
            if state.withLock({ $0.isDeaf }) {
                await Task.detached { try? await Task.sleep(for: .milliseconds(2)) }.value
            } else {
                try await Task.sleep(for: .milliseconds(2))
            }
        }
        try Task.checkCancellation()
        let data = try state.withLock { state -> Data in
            state.asked.append(piece.name)
            if state.isOffline || state.piecesLeft <= 0 || state.broken.contains(piece.name) {
                throw URLError(.networkConnectionLost)
            }
            state.piecesLeft -= 1
            guard !state.missing.contains(piece.name), var data = state.edition.files[piece.name] else {
                throw LibraryProblem.missing(piece.name)
            }
            if let times = state.damaged[piece.name], times > 0 {
                state.damaged[piece.name] = times - 1
                data[data.count / 2] ^= 1
            }
            return data[piece.range]
        }
        received(data.count / 2)
        try data.write(to: parts.appending(path: piece.key), options: .atomic)
    }

    func stopUnwaited() async { state.withLock { $0.stopsOfUnwaited += 1 } }

    func stop(except files: [String: Bool]) async {
        while state.withLock({ $0.isSlowToStop }) { try? await Task.sleep(for: .milliseconds(2)) }
        state.withLock { $0.goesOnWith = files }
    }
}

/// A phone with an app that has an edition in it, and what the server has.
struct Phone {
    let root: URL
    let bundle: URL
    let server: MadeUpServer
    var free = 1 << 40

    init(_ edition: MadeUpEdition) throws {
        let folder = try temporaryFolder()
        (root, bundle) = (folder.appending(path: "Trails"), folder.appending(path: "App"))
        try edition.write(to: bundle)
        server = MadeUpServer(edition, parts: root.appending(path: "parts"))
    }

    var store: LibraryStore { LibraryStore(root: root, bundle: bundle, keys: [MadeUpEdition.key]) }

    /// A new version of the app comes with another edition.
    func updateApp(_ change: (inout MadeUpEdition) -> Void) throws {
        try FileManager.default.removeItem(at: bundle)
        try MadeUpEdition.make(change).write(to: bundle)
    }

    /// The app is opened anew.
    func library(disk: Disk = Disk()) -> Library {
        var store = store
        store.disk = disk
        return Library(
            store: store, quick: server, slow: server, space: FreeSpace { [free] _ in free },
            rule: { [server] in server.state.withLock(\.rule) })
    }

    /// A disk that can be changed so many times, and is full then.
    static func fullDisk(after changes: Int) -> Disk {
        let left = Mutex(changes)
        return Disk {
            try left.withLock { left in
                left -= 1
                if left < 0 { throw POSIXError(.ENOSPC) }
            }
        }
    }

    /// All files under a folder.
    func files(_ folder: String) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: root.appending(path: folder).path)) ?? []).sorted()
    }
}

extension Library {
    /// - Parameter onCellular: "Use cellular now", said right now.
    func getMap(of region: Region.ID, onCellular: Bool) async throws(LibraryProblem) {
        try await getMap(of: region, cellularSaidAt: onCellular ? rule().timesTurnedOn : nil)
    }

    /// Waits until nothing is downloaded any more.
    func rest() async -> [Region.ID: RegionMap] {
        await settle()
        return Dictionary(uniqueKeysWithValues: regions().map { ($0.id, $0) })
    }
}
