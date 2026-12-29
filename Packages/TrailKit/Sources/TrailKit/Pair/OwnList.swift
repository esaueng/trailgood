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

    init(state: String = "", number: Int64 = 0) { (self.state, self.number) = (state, number) }

    /// For WatchConnectivity.
    public var message: [String: Any] { ["state": state, "number": number] }

    public init?(_ message: [String: Any]) {
        guard let state = message["state"] as? String, let number = message["number"] as? Int64 else { return nil }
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
        guard let parcel = try? PropertyListDecoder().decode(OwnParcel.self, from: data) else { throw Problem.damaged }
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
/// before        the one from before that, until this one has been on the screen
/// new/          what has come and nobody has looked at yet
/// ```
///
/// One that has stopped the app is removed, as the iPhone has it and can send it again.
public struct OwnListStore: Sendable {
    public let root: URL
    var disk = Disk()
    private let notes: StepNotes?

    /// Looking which is the newest and putting it in its place is one step.
    private static let changes = Mutex(())

    public init(root: URL, notes: StepNotes? = nil) { (self.root, self.notes) = (root, notes) }

    private var file: URL { root.appending(path: "list") }
    private var before: URL { root.appending(path: "before") }
    private var inbox: URL { root.appending(path: "new", directoryHint: .isDirectory) }

    /// To be called right where the system hands over a file, as it removes that right after.
    /// - Parameter state: Of the list in it, as the iPhone says. Nil from an older app there.
    public func keep(parcel: URL, state: String? = nil) throws {
        let thing = state.map(Self.thing) ?? .file(.list, parcel)
        // The system hands it over each time the app opens, until this has returned once.
        if notes?.isAside(thing) == true { throw OwnParcel.Problem.damaged }
        let step = notes?.begin(.keepOwn, [thing])
        defer { step?.end() }
        try disk.makeFolder(root)
        try? disk.excludeFromBackups(root)
        try disk.makeFolder(inbox)
        // So that it is known what it is before anyone reads it.
        let name = UUID().uuidString + (state.map { "." + Self.thing($0).name } ?? "")
        let place = inbox.appending(path: name)
        // Within one disk this takes no room.
        do { try disk.rename(parcel, to: place) } catch { try disk.copy(parcel, to: place) }
    }

    #if DEBUG
        /// As if it came from an iPhone, through the same file. For tests of the watch app.
        public func keep(_ list: OwnList, number: Int64) throws {
            let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
            let parcel = try OwnParcel(number: number, list)
            try parcel.write(to: file)
            try keep(parcel: file, state: parcel.state)
        }
    #endif

    /// The newest of what has come takes the place of the list. That stays when nothing newer is among it, or nothing that
    /// this app can read, and on a full disk, where it is tried again the next time.
    public func takeNew() {
        Self.changes.withLock { _ in
            let files = disk.contents(of: inbox)
            guard !files.isEmpty else { return }
            let (held, isInPlace): (Int64, Bool)
            do {
                let current = try current()
                (held, isInPlace) = (current?.parcel.number ?? 0, current?.file == file)
            } catch { return }
            var best: (file: URL, number: Int64)?
            for file in files {
                do {
                    let state = file.pathExtension
                    let known = state.isEmpty ? [] : [Self.thing(state)]
                    let parcel = try read(file, [.file(.list, file)] + known).parcel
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
            guard let best else { return }
            if notes != nil, isInPlace { try? disk.rename(file, to: before) }
            try? disk.rename(best.file, to: file)
        }
    }

    /// The list and its file, once it was read. As long as nobody has read all of it, it is a step that can stop the app.
    private func read(_ file: URL, _ known: [StepNotes.Thing]) throws -> (parcel: OwnParcel, list: OwnList) {
        if let notes, known.contains(where: notes.isAside) { throw OwnParcel.Problem.damaged }
        let step = notes?.begin(.readOwn, known)
        defer { step?.end() }
        let parcel = try OwnParcel(contentsOf: file)
        // It can come again in another file.
        let state = Self.thing(parcel.state)
        if notes?.isAside(state) == true { throw OwnParcel.Problem.damaged }
        step?.add(state)
        return (parcel, try parcel.list())
    }

    private static func thing(_ state: String) -> StepNotes.Thing { .init(.own, state) }

    /// The note that a list is being shown. None for an empty one.
    public func willBeShown(_ word: OwnWord) -> StepNotes.Step? {
        word.state.isEmpty ? nil : notes?.begin(.showOwn, [Self.thing(word.state)])
    }

    /// The hiker has seen the list for a moment.
    public func wasShown() { if notes != nil { try? disk.remove(before) } }

    /// What is there now and what to say about it. Nothing and an empty list are the same. Throws when it can't be read now:
    /// then there is nothing to say.
    public func held() throws -> (list: OwnList, word: OwnWord) {
        try current().map { ($0.list, $0.parcel.word) } ?? (OwnList(), OwnWord())
    }

    /// Nil when there is none, or it is damaged and the iPhone has to send it again. Where the list has stopped the app that is
    /// the one from before it.
    private func current() throws -> (parcel: OwnParcel, list: OwnList, file: URL)? {
        for file in notes == nil ? [file] : [file, before] {
            // Nothing to note.
            if notes != nil, disk.size(of: file) == nil { continue }
            do {
                let read = try read(file, [.file(.list, file, withTime: true)])
                return (read.parcel, read.list, file)
            } catch CocoaError.fileReadNoSuchFile {
            } catch is OwnParcel.Problem {
            }
        }
        return nil
    }
}
