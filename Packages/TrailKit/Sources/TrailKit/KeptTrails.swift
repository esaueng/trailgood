import Foundation
import Synchronization

/// The trails a hiker has kept for later: one small file on the device, with only their ids and when they were kept.
///
/// A trail that newer data no longer has stays in the file, as the next data can have it again.
public struct KeptTrails: Sendable {
    private struct Saved: Codable, Equatable {
        static let version = 1

        struct Kept: Codable, Equatable {
            var id: Hike.ID
            /// Unix seconds.
            var at: Double
        }

        var version = Saved.version
        var trails: [Kept] = []
    }

    enum Problem: Error { case newer }

    /// Reading the file and writing it back changed is one step.
    private static let changes = Mutex(())
    private let file: URL
    var disk = Disk()
    var now: @Sendable () -> Double = { Date.now.timeIntervalSince1970 }

    /// - Parameter folder: Where the file is.
    public init(folder: URL) { file = folder.appending(path: "trails.json") }

    /// The one kept last comes first. None when the file can't be read.
    public var all: [Hike.ID] {
        ((try? load()) ?? Saved()).trails.sorted { ($0.at, $1.id) > ($1.at, $0.id) }.map(\.id)
    }

    public func keep(_ id: Hike.ID) throws {
        try change { saved in
            if !saved.trails.contains(where: { $0.id == id }) { saved.trails.append(.init(id: id, at: now())) }
        }
    }

    public func remove(_ id: Hike.ID) throws { try change { $0.trails.removeAll { $0.id == id } } }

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
