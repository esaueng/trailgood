import Foundation
import Synchronization

/// A trail or a route of the hiker's own that has a star.
public enum Favorite: Sendable, Hashable {
    case trail(Hike.ID)
    case route(Route.ID)
}

/// What a hiker has given a star: one small file on the device, with only the ids and when each got its star.
///
/// A trail that newer data no longer has stays in the file, as the next data can have it again.
public struct Favorites: Sendable {
    /// The trails were there first, when they were kept for later. They became favorites, in the same file.
    private struct Saved: Codable, Equatable {
        static let version = 1

        struct Starred<ID: Codable & Hashable>: Codable, Equatable {
            var id: ID
            /// Unix seconds.
            var at: Double
        }

        var version = Saved.version
        var trails: [Starred<Hike.ID>] = []
        /// Nil in a file from before routes could have a star.
        var routes: [Starred<Route.ID>]?

        init() {}

        /// Without what is damaged in it, so that one bad entry doesn't take the others along.
        init(from decoder: any Decoder) throws {
            struct Entry<ID: Codable & Hashable>: Decodable {
                let starred: Starred<ID>?
                init(from decoder: any Decoder) throws { starred = try? Starred(from: decoder) }
            }
            let saved = try decoder.container(keyedBy: CodingKeys.self)
            version = try saved.decode(Int.self, forKey: .version)
            trails = (try? saved.decode([Entry<Hike.ID>].self, forKey: .trails))?.compactMap(\.starred) ?? []
            routes = (try? saved.decodeIfPresent([Entry<Route.ID>].self, forKey: .routes))?.compactMap(\.starred)
        }
    }

    enum Problem: Error { case newer }

    /// Reading the file and writing it back changed is one step.
    private static let changes = Mutex(())
    private let file: URL
    var disk = Disk()
    var now: @Sendable () -> Double = { Date.now.timeIntervalSince1970 }

    /// - Parameter folder: Where the file is.
    public init(folder: URL) { file = folder.appending(path: "trails.json") }

    /// The one that got its star last comes first. None when the file can't be read.
    public var all: [Favorite] { (try? read()) ?? [] }

    /// The same, but it throws when there is a file that can't be read now, so that this doesn't look like no stars at all.
    func read() throws -> [Favorite] {
        let saved = try load()
        let trails = saved.trails.map { (favorite: Favorite.trail($0.id), at: $0.at, name: $0.id) }
        let routes = (saved.routes ?? []).map { (favorite: Favorite.route($0.id), at: $0.at, name: $0.id.uuidString) }
        return (trails + routes).sorted { ($0.at, $1.name) > ($1.at, $0.name) }.map(\.favorite)
    }

    public func add(_ favorite: Favorite) throws {
        try change { saved in
            switch favorite {
            case .trail(let id):
                if !saved.trails.contains(where: { $0.id == id }) { saved.trails.append(.init(id: id, at: now())) }
            case .route(let id):
                if saved.routes?.contains(where: { $0.id == id }) != true {
                    saved.routes = (saved.routes ?? []) + [.init(id: id, at: now())]
                }
            }
        }
    }

    public func remove(_ favorite: Favorite) throws {
        try change { saved in
            switch favorite {
            case .trail(let id): saved.trails.removeAll { $0.id == id }
            case .route(let id): saved.routes?.removeAll { $0.id == id }
            }
        }
    }

    /// Throws when the file is there but can't be read now, such as on a locked phone, or was written by a newer app: then
    /// it must not be written over.
    private func load() throws -> Saved {
        let data: Data
        do { data = try Data(contentsOf: file) } catch CocoaError.fileReadNoSuchFile { return Saved() }
        guard let saved = try? JSONDecoder().decode(Saved.self, from: data) else {
            struct Version: Decodable { var version: Int }
            if let version = try? JSONDecoder().decode(Version.self, from: data).version, version > Saved.version {
                throw Problem.newer
            }
            // Damaged. Nothing in it can be saved.
            return Saved()
        }
        if saved.version > Saved.version { throw Problem.newer }
        return saved
    }

    private func change(_ change: (inout Saved) -> Void) throws {
        try Self.changes.withLock { _ in
            let before = try load()
            var after = before
            change(&after)
            guard after != before else { return }
            try disk.makeFolder(file.deletingLastPathComponent())
            try disk.write(JSONEncoder().encode(after), to: file)
        }
    }
}
