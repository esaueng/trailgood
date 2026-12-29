import CryptoKit
import Foundation
import Synchronization
import WaterKit

/// What a hiker has made their own on the iPhone, for the watch to show: their routes, and what has a star. It only goes that
/// way, so there are never two that differ.
public struct OwnList: Sendable, Hashable {
    /// Newest first.
    public var routes: [Route]
    /// The one that got its star last comes first. A trail or route in it can be gone.
    public var favorites: [Favorite]

    public init(routes: [Route] = [], favorites: [Favorite] = []) {
        (self.routes, self.favorites) = (routes, favorites)
    }

    /// As it is on this iPhone. Throws when something is there that can't be read now: half a list would look as if the rest
    /// were deleted.
    public init(routes: RouteStore, favorites: Favorites) throws {
        self.init(routes: try routes.read(), favorites: try favorites.read())
    }

    public var isEmpty: Bool { routes.isEmpty && favorites.isEmpty }

    public func route(_ id: Route.ID) -> Route? { routes.first { $0.id == id } }

    /// The routes without a star.
    public var otherRoutes: [Route] {
        let starred = Set(favorites)
        return routes.filter { !starred.contains(.route($0.id)) }
    }
}

/// What a watch says about the list it has, so that the iPhone sends another only when it has to.
public struct OwnWord: Sendable, Hashable, Codable {
    /// Of what is in it. Empty when nothing is.
    public var state: String
    /// Only grows, so an older list that comes late is known as one.
    /// Milliseconds, which are too many for the `Int` of a watch with 32-bit numbers (Series 6 to 8, SE 2).
    public var number: Int64
    /// Any other is damaged. The iPhone goes on from it, and the largest `Int64` has no next one: the app would stop there.
    static let numbers: ClosedRange<Int64> = 0...(1 << 53)

    /// What a newer list has to be above. After the last number none could come, so the watch takes any then. Only a
    /// damaged file can have that one: as a time it is 285,000 years away.
    var floor: Int64 { number < Self.numbers.upperBound ? number : 0 }

    /// The number of a list that is newer than all of these, by the clock where that is ahead of them.
    static func next(after words: [OwnWord], at time: Date) -> Int64 {
        let last = Double(numbers.upperBound - 1)
        return max(Int64(min(max(time.timeIntervalSince1970 * 1000, 0), last)), (words.map(\.floor).max() ?? 0) + 1)
    }

    init(state: String = "", number: Int64 = 0) { (self.state, self.number) = (state, number) }

    /// For WatchConnectivity.
    public var message: [String: Any] { ["state": state, "number": number] }

    public init?(_ message: [String: Any]) {
        guard let state = message["state"] as? String, let number = message["number"] as? Int64,
            Self.numbers.contains(number)
        else { return nil }
        self.init(state: state, number: number)
    }
}

/// An `OwnList` in one file. All of it goes each time: it is small, and there is nothing to put together.
struct OwnParcel: Sendable, Codable {
    /// Of the file. One from a newer app is left alone, and what is there stays.
    static let version = 1
    /// More than a thousand long routes, bytes. An app on a watch gets little memory.
    static let largest = 1 << 26

    enum Problem: Error { case newer, damaged, tooLarge }

    var version = OwnParcel.version
    var number: Int64
    /// The hash of `contents` before it was packed. Empty when nothing is in the list.
    var state: String
    var contents: Data

    var word: OwnWord { OwnWord(state: state, number: number) }

    init(number: Int64 = 0, _ list: OwnList) throws {
        let encoder = JSONEncoder()
        // The same list always gives the same text.
        encoder.outputFormatting = .sortedKeys
        let text = try encoder.encode(
            Written(
                routes: list.routes.map { route in
                    var rest = route
                    rest.line = []
                    return Way(route: rest, line: PackedLines([route.line]))
                },
                favorites: list.favorites.map(Star.init)))
        guard text.count <= Self.largest else { throw Problem.tooLarge }
        self.number = number
        state = list.isEmpty ? "" : SHA256.hash(data: text).hex
        contents = try Gzip.compress(text)
    }

    init(contentsOf file: URL) throws {
        let data = try Data(contentsOf: file)
        struct Version: Decodable { var version: Int }
        if let version = try? PropertyListDecoder().decode(Version.self, from: data).version, version > Self.version {
            throw Problem.newer
        }
        guard let parcel = try? PropertyListDecoder().decode(OwnParcel.self, from: data),
            OwnWord.numbers.contains(parcel.number)
        else { throw Problem.damaged }
        self = parcel
    }

    func write(to file: URL) throws {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        try encoder.encode(self).write(to: file, options: .atomic)
    }

    /// Without what this app can't read: a route or star that is damaged or from a newer app doesn't take the others along.
    func list() throws -> OwnList {
        guard let text = try? Gzip.decompress(contents, limit: Self.largest),
            state.isEmpty || SHA256.hash(data: text).hex == state,
            let read = try? JSONDecoder().decode(Read.self, from: text)
        else { throw Problem.damaged }
        var (ids, stars) = (Set<Route.ID>(), Set<Favorite>())
        return OwnList(
            routes: read.routes.compactMap { entry in
                guard let way = entry.value, let line = way.line.lines.first, line.count >= 2 else { return nil }
                var route = way.route
                route.line = line
                return route.isSound && ids.insert(route.id).inserted ? route : nil
            },
            favorites: read.favorites.compactMap(\.value?.favorite).filter { stars.insert($0).inserted })
    }

    private struct Way: Codable {
        /// Without its line, which is packed.
        var route: Route
        var line: PackedLines
    }

    private struct Star: Codable {
        var trail: Hike.ID?
        var route: Route.ID?

        init(_ favorite: Favorite) {
            switch favorite {
            case .trail(let id): trail = id
            case .route(let id): route = id
            }
        }

        var favorite: Favorite? { trail.map { .trail($0) } ?? route.map { .route($0) } }
    }

    private struct Written: Encodable {
        var routes: [Way]
        var favorites: [Star]
    }

    private struct Read: Decodable {
        struct Entry<Value: Decodable>: Decodable {
            let value: Value?
            init(from decoder: any Decoder) throws { value = try? Value(from: decoder) }
        }
        var routes: [Entry<Way>]
        var favorites: [Entry<Star>]
    }
}

/// Where the watch keeps the list from the iPhone.
///
/// ```
/// list          the one it shows, just as it came: after an update the app may read more of it
/// new/          what has come and nobody has looked at yet
/// ```
public struct OwnListStore: Sendable {
    public let root: URL
    var disk = Disk()

    /// Looking which is the newest and putting it in its place is one step.
    private static let changes = Mutex(())

    public init(root: URL) { self.root = root }

    private var file: URL { root.appending(path: "list") }
    private var inbox: URL { root.appending(path: "new", directoryHint: .isDirectory) }

    /// To be called right where the system hands over a file, as it removes that right after.
    public func keep(parcel: URL) throws {
        try disk.makeFolder(root)
        try? disk.excludeFromBackups(root)
        try disk.makeFolder(inbox)
        let place = inbox.appending(path: UUID().uuidString)
        // Within one disk this takes no room.
        do { try disk.rename(parcel, to: place) } catch { try disk.copy(parcel, to: place) }
    }

    #if DEBUG
        /// As if it came from an iPhone, through the same file. For tests of the watch app.
        public func keep(_ list: OwnList, number: Int64) throws {
            let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
            try OwnParcel(number: number, list).write(to: file)
            try keep(parcel: file)
        }
    #endif

    /// The newest of what has come takes the place of the list. That stays when nothing newer is among it, or nothing that
    /// this app can read, and on a full disk, where it is tried again the next time.
    public func takeNew() {
        Self.changes.withLock { _ in
            let files = disk.contents(of: inbox)
            guard !files.isEmpty else { return }
            let held: Int64
            do { held = try heldParcel()?.word.floor ?? 0 } catch { return }
            var best: (file: URL, number: Int64)?
            for file in files {
                do {
                    let parcel = try OwnParcel(contentsOf: file)
                    _ = try parcel.list()
                    guard parcel.number > max(held, best?.number ?? 0) else {
                        try? disk.remove(file)
                        continue
                    }
                    if let best { try? disk.remove(best.file) }
                    best = (file, parcel.number)
                } catch is OwnParcel.Problem {
                    try? disk.remove(file)
                } catch {
                    // It can't be read now, such as on a locked watch.
                }
            }
            if let best { try? disk.rename(best.file, to: file) }
        }
    }

    /// What is there now and what to say about it. Nothing and an empty list are the same. Throws when it can't be read now:
    /// then there is nothing to say.
    public func held() throws -> (list: OwnList, word: OwnWord) {
        guard let parcel = try heldParcel(), let list = try? parcel.list() else { return (OwnList(), OwnWord()) }
        return (list, parcel.word)
    }

    /// Nil when there is none, or it is damaged and the iPhone has to send it again.
    private func heldParcel() throws -> OwnParcel? {
        do {
            return try OwnParcel(contentsOf: file)
        } catch CocoaError.fileReadNoSuchFile {
            return nil
        } catch is OwnParcel.Problem {
            return nil
        }
    }
}
