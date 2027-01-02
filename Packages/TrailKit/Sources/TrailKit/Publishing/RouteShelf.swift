import CryptoKit
import Foundation

/// The list of all published routes, as the service gives it to everybody.
enum RouteList {
    static let format = 1
    /// Bytes, and routes. Far more than there will be.
    static let largest = 16 << 20
    static let most = 20_000

    /// What tests put into the decoder in place of `most`.
    static let atMost = CodingUserInfoKey(rawValue: "most")!

    struct File: Decodable {
        var format: Int
        var routes: [Entry] = []

        private enum Key: CodingKey { case format, routes }
        init(from decoder: any Decoder) throws {
            let values = try decoder.container(keyedBy: Key.self)
            format = try values.decode(Int.self, forKey: .format)
            var all = try values.nestedUnkeyedContainer(forKey: .routes)
            let most = decoder.userInfo[RouteList.atMost] as? Int ?? RouteList.most
            // The others aren't even looked at.
            while !all.isAtEnd, routes.count < most { routes.append(try all.decode(Entry.self)) }
        }
    }
    /// Which of two lists is the newer one. The service makes it, and nobody signs it: share/README.md, "The list", says what it is good for.
    private struct Number: Decodable { var number: Int }
    static func number(of data: Data) -> Int? { (try? JSONDecoder().decode(Number.self, from: data))?.number }

    /// Whether `old`, which is on this iPhone, is the newer one of the two. The list of photos has the same rule.
    static func isNewer(_ old: Data, than new: Data, at now: Date) -> Bool {
        guard let have = number(of: old), have > number(of: new) ?? 0 else { return false }
        // The numbers are ms. One from the future is wrong, and would keep out every list for who knows how long.
        return Double(have) / 1000 < now.timeIntervalSince1970 + RouteShelf.day
    }

    /// One that can't be read is left out, and the others are used.
    struct Entry: Decodable {
        var route: PublishedRoute?
        var key: String?
        var signature: Data?

        private enum Key: CodingKey { case key, ed25519 }
        init(from decoder: any Decoder) {
            route = try? PublishedRoute(from: decoder)
            let values = try? decoder.container(keyedBy: Key.self)
            key = try? values?.decode(String.self, forKey: .key)
            signature = (try? values?.decode(String.self, forKey: .ed25519)).flatMap { Data(base64Encoded: $0) }
        }
    }

    /// The routes that one of `keys` has signed. Throws when it isn't such a list at all.
    static func read(_ data: Data, keys: [SigningKey]) throws -> [PublishedRoute] {
        guard data.count <= largest else { throw CocoaError(.fileReadTooLarge) }
        let file = try JSONDecoder().decode(File.self, from: data)
        guard file.format == format else { throw CocoaError(.fileReadCorruptFile) }
        var ids: Set<String> = []
        return file.routes.compactMap { entry in
            guard let route = entry.route, let signature = entry.signature,
                keys.contains(where: {
                    $0.id == entry.key && $0.key.isValidSignature(signature, for: route.message(key: $0.id))
                }),
                // Signed or not, nobody gets to see what doesn't show.
                !route.name.isEmpty, Route.clean(route.name) == route.name, route.route != nil,
                ids.insert(route.id).inserted
            else { return nil }
            return route
        }
    }
}

/// The published routes on this iPhone, and which of them the hiker doesn't want to see any more. Apart from the hiker's own routes, and not
/// in backups.
public struct RouteShelf: Sendable {
    private let folder: URL
    private let keys: [SigningKey]
    var disk = Disk()
    private var list: URL { folder.appending(path: "list.json") }
    private var hidden: URL { folder.appending(path: "hidden.json") }
    private var left: URL { folder.appending(path: "left.json") }
    /// s. The list is for everybody the same, and asked for no more often than this.
    static let day = 86_400.0

    /// - Parameter keys: For tests. None of them may be a key for trails.
    public init(folder: URL, keys: [SigningKey]? = nil) {
        (self.folder, self.keys) = (folder, keys ?? SigningKey.forRoutes)
    }

    /// The ones to show. Each signature is checked again, so off the main thread.
    public func routes() -> [PublishedRoute] {
        guard let data = try? Data(contentsOf: list), let all = try? RouteList.read(data, keys: keys) else { return [] }
        let hidden = Set(ids(in: hidden)).union(ids(in: left))
        return all.filter { !hidden.contains($0.id) }
    }

    /// Whether it is time to ask for a new one. Also when the clock was wrong.
    public func isOld(at now: Date = .now) -> Bool {
        let values = try? list.resourceValues(forKeys: [.contentModificationDateKey])
        guard let date = values?.contentModificationDate else { return true }
        return !(0..<Self.day).contains(now.timeIntervalSince(date))
    }

    /// In place of the old one, which stays when this isn't a list, or an older one. What isn't in it is gone with that.
    public func take(_ data: Data, at now: Date = .now) throws {
        let routes = try RouteList.read(data, keys: keys)
        if let have = try? Data(contentsOf: list), RouteList.isNewer(have, than: data, at: now) {
            // It has been asked for today all the same.
            try? FileManager.default.setAttributes([.modificationDate: now], ofItemAtPath: list.path)
            return
        }
        try makeFolder()
        try disk.write(data, to: list)
        // The service has taken them off, and a list from before that is never taken again.
        let there = Set(routes.map(\.id))
        let before = ids(in: left)
        let after = before.filter(there.contains)
        if after != before { try? disk.write(JSONEncoder().encode(after), to: left) }
    }

    private func ids(in file: URL) -> [String] {
        (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode([String].self, from: $0) } ?? []
    }

    /// For good, on this iPhone only.
    public func hide(_ id: PublishedRoute.ID) throws { try add([id], to: hidden) }

    /// The hiker's own ones that are taken back. The list here still has them until the next one comes, and nobody else knows by then
    /// that they aren't from another hiker.
    func leaveOut(_ ids: some Sequence<PublishedRoute.ID>) throws { try add(ids, to: left) }
    public var leftOut: [PublishedRoute.ID] { ids(in: left) }

    private func add(_ new: some Sequence<PublishedRoute.ID>, to file: URL) throws {
        let before = ids(in: file)
        let new = Set(new).subtracting(before)
        guard !new.isEmpty else { return }
        try makeFolder()
        try disk.write(JSONEncoder().encode(before + new.sorted()), to: file)
    }

    private func makeFolder() throws {
        try disk.makeFolder(folder)
        try disk.excludeFromBackups(folder)
    }
}

/// Finds the routes that go along a trail, or are near a place.
public struct RouteFinder: Sendable {
    public struct Found: Sendable, Identifiable {
        public let published: PublishedRoute
        public let line: [Coordinate]
        public var id: PublishedRoute.ID { published.id }
        let bounds: Bounds
    }
    public let all: [Found]

    public init(_ routes: [PublishedRoute] = []) {
        all = routes.compactMap { route in
            RouteLine.decode(route.line).map { Found(published: route, line: $0, bounds: Bounds($0)) }
        }
    }

    private init(all: [Found]) { self.all = all }

    public func without(_ ids: Set<PublishedRoute.ID>) -> RouteFinder {
        RouteFinder(all: all.filter { !ids.contains($0.id) })
    }

    public subscript(_ id: PublishedRoute.ID) -> PublishedRoute? { all.first { $0.id == id }?.published }

    /// This close to a trail it is on it, m. Lines are thinned by 3 m, and the trails can have moved a little since.
    private static let near = 15.0
    private static let step = 20.0
    /// A route has to go along it for so many m, or for half of a short one. Else it only crosses it.
    private static let least = 300.0

    /// Those that go along this trail, the one that has most of it first.
    @concurrent
    public func along(_ hike: Hike) async -> [PublishedRoute] {
        let bounds = Bounds(hike.lines.joined().map(\.self))
        let candidates = all.filter { bounds.meets($0.bounds, margin: Self.near) }
        guard !candidates.isEmpty else { return [] }
        let trail = NearLines(hike.lines)
        let least = min(Self.least, hike.lines.reduce(0) { $0 + Route.length(of: $1) } / 2)
        return candidates.map { found in
            var along = 0.0
            for (a, b) in zip(found.line, found.line.dropFirst()) {
                let length = a.distance(to: b)
                let steps = max(Int((length / Self.step).rounded(.up)), 1)
                for step in 0..<steps {
                    let share = (Double(step) + 0.5) / Double(steps)
                    let place = Coordinate(
                        latitude: a.latitude + share * (b.latitude - a.latitude),
                        longitude: a.longitude + share * (b.longitude - a.longitude))
                    if trail.has(place, within: Self.near) { along += length / Double(steps) }
                }
            }
            return (found.published, along)
        }
        .filter { $0.1 >= least }.sorted { ($0.1, $1.0.id) > ($1.1, $0.0.id) }.map(\.0)
    }

    /// Those with this word in their name, or all without one, the nearest first.
    @concurrent
    public func find(_ word: String = "", from place: Coordinate?) async -> [PublishedRoute] {
        let fitting = all.filter { word.isEmpty || $0.published.name.localizedStandardContains(word) }
        guard let place else {
            return fitting.map(\.published).sorted {
                ($0.name.localizedLowercase, $0.id) < ($1.name.localizedLowercase, $1.id)
            }
        }
        return fitting.map { ($0.published, place.distance(to: $0.line)) }
            .sorted { ($0.1, $0.0.id) < ($1.1, $1.0.id) }.map(\.0)
    }
}

/// The pieces of some lines by where they are.
private struct NearLines {
    private struct Cell: Hashable { var x, y: Int32 }
    /// Degrees: about 110 m high, and 80 m wide.
    private static let size = 0.001
    private var cells: [Cell: [(Coordinate, Coordinate)]] = [:]

    init(_ lines: [[Coordinate]]) {
        // More than `near` to each side.
        let margin = 0.0003
        for line in lines {
            for (a, b) in zip(line, line.dropFirst()) {
                let first = Self.cell(min(a.latitude, b.latitude) - margin, min(a.longitude, b.longitude) - margin)
                let last = Self.cell(max(a.latitude, b.latitude) + margin, max(a.longitude, b.longitude) + margin)
                for x in first.x...last.x {
                    for y in first.y...last.y { cells[Cell(x: x, y: y), default: []].append((a, b)) }
                }
            }
        }
    }

    private static func cell(_ latitude: Double, _ longitude: Double) -> Cell {
        Cell(x: Int32((longitude / size).rounded(.down)), y: Int32((latitude / size).rounded(.down)))
    }

    func has(_ place: Coordinate, within reach: Double) -> Bool {
        cells[Self.cell(place.latitude, place.longitude)]?.contains { place.distance(to: [$0.0, $0.1]) <= reach }
            ?? false
    }
}
