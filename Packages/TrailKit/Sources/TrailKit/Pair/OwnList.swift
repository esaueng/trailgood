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

/// Which list it is: what goes with every one, and what a watch says about the one it has, so that the iPhone sends another
/// only when it has to.
///
/// It is written with a seal, and read only when that fits. A damaged number could otherwise be so high that no newer list
/// came after it.
public struct OwnWord: Sendable, Hashable, Codable {
    /// Of what is in it. Empty when nothing is.
    public var state: String
    /// Only grows, so an older list that comes late is known as one.
    /// Milliseconds, which are too many for the `Int` of a watch with 32-bit numbers (Series 6 to 8, SE 2).
    public var number: Int64

    private enum CodingKeys: String, CodingKey { case state, number, seal }

    init(state: String = "", number: Int64 = 0) { (self.state, self.number) = (state, number) }

    private var seal: String { SHA256.hash(data: Data("\(number) \(state)".utf8)).hex }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            state: try values.decode(String.self, forKey: .state),
            number: try values.decode(Int64.self, forKey: .number))
        guard try values.decode(String.self, forKey: .seal) == seal else {
            throw DecodingError.dataCorruptedError(forKey: .seal, in: values, debugDescription: "The seal is broken.")
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(state, forKey: .state)
        try values.encode(number, forKey: .number)
        try values.encode(seal, forKey: .seal)
    }

    /// For WatchConnectivity.
    public var message: [String: Any] { ["state": state, "number": number, "seal": seal] }

    public init?(_ message: [String: Any]) {
        guard let state = message["state"] as? String, let number = message["number"] as? Int64 else { return nil }
        self.init(state: state, number: number)
        guard message["seal"] as? String == seal else { return nil }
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
    /// Its state is the hash of `contents` before it was packed, and empty when nothing is in the list.
    var word: OwnWord
    var contents: Data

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
        word = OwnWord(state: list.isEmpty ? "" : SHA256.hash(data: text).hex, number: number)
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
            word.state.isEmpty || SHA256.hash(data: text).hex == word.state,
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

    /// Which list is in `list`, once that was read. Nil while the one before it is used.
    private final class InPlace: Sendable { let word = Mutex<OwnWord?>(nil) }
    private let inPlace = InPlace()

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
            try keep(parcel: file, state: parcel.word.state)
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
                (held, isInPlace) = (current?.parcel.word.number ?? 0, current?.file == file)
            } catch { return }
            var best: (file: URL, word: OwnWord)?
            for file in files {
                do {
                    let state = file.pathExtension
                    let known = state.isEmpty ? [] : [Self.thing(state)]
                    let parcel = try read(file, [.file(.list, file)] + known).parcel
                    guard parcel.word.number > max(held, best?.word.number ?? 0) else {
                        try? disk.remove(file)
                        continue
                    }
                    if let best { try? disk.remove(best.file) }
                    best = (file, parcel.word)
                } catch is OwnParcel.Problem {
                    try? disk.remove(file)
                } catch {
                    // It can't be read now, such as on a locked watch.
                }
            }
            guard let best else { return }
            if notes != nil, isInPlace { try? disk.rename(file, to: before) }
            let isThere = (try? disk.rename(best.file, to: file)) != nil
            inPlace.word.withLock { $0 = isThere ? best.word : nil }
        }
    }

    /// The list and its file, once it was read. As long as nobody has read all of it, it is a step that can stop the app.
    private func read(_ file: URL, _ known: [StepNotes.Thing]) throws -> (parcel: OwnParcel, list: OwnList) {
        if let notes, known.contains(where: notes.isAside) { throw OwnParcel.Problem.damaged }
        let step = notes?.begin(.readOwn, known)
        defer { step?.end() }
        let parcel = try OwnParcel(contentsOf: file)
        // It can come again in another file.
        let state = Self.thing(parcel.word.state)
        if notes?.isAside(state) == true { throw OwnParcel.Problem.damaged }
        step?.add(state)
        return (parcel, try parcel.list())
    }

    private static func thing(_ state: String) -> StepNotes.Thing { .init(.own, state) }

    /// The note that a list is being shown. None for an empty one.
    public func willBeShown(_ word: OwnWord) -> StepNotes.Step? {
        word.state.isEmpty ? nil : notes?.begin(.showOwn, [Self.thing(word.state)])
    }

    /// The hiker has seen this list for a moment, so the one before it isn't needed any more. Unless it is that one, or a newer one
    /// has come meanwhile that nobody has seen yet.
    public func wasShown(_ word: OwnWord) {
        guard notes != nil else { return }
        Self.changes.withLock { _ in if inPlace.word.withLock({ $0 }) == word { try? disk.remove(before) } }
    }

    /// What is there now and what to say about it. Nothing and an empty list are the same. Throws when it can't be read now:
    /// then there is nothing to say.
    public func held() throws -> (list: OwnList, word: OwnWord) {
        try Self.changes.withLock { _ in try current() }.map { ($0.list, $0.parcel.word) } ?? (OwnList(), OwnWord())
    }

    /// Nil when there is none, or it is damaged and the iPhone has to send it again. Where the list has stopped the app that is
    /// the one from before it.
    private func current() throws -> (parcel: OwnParcel, list: OwnList, file: URL)? {
        for file in notes == nil ? [file] : [file, before] {
            // Nothing to note.
            if notes != nil, disk.size(of: file) == nil { continue }
            do {
                let read = try read(file, [.file(.list, file)])
                inPlace.word.withLock { $0 = file == self.file ? read.parcel.word : nil }
                return (read.parcel, read.list, file)
            } catch CocoaError.fileReadNoSuchFile {
            } catch is OwnParcel.Problem {
            }
        }
        return nil
    }
}
