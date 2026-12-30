import Foundation
import Synchronization

/// Several files of the map as one: the whole state from far away, and some regions from close up. Which of them are there can
/// differ from watch to watch, and the map has no hole anywhere: where a tile is missing, the one farther out is there instead.
public final class MapFiles: Sendable {
    /// A tile, and which one it is: the one that was asked for, or one farther out that has it in it.
    public struct Found: Sendable {
        public let id: MapTileID
        public let tile: MapTile
    }

    private struct Memory {
        /// The last one used is at the end.
        var tiles: [Found] = []
        var bytes = 0
        /// They can't be read, and that doesn't change.
        var damaged: Set<MapTileID> = []
    }

    private let archives: [MapArchive]
    /// Bytes.
    private let limit: Int
    private let memory = Mutex(Memory())

    /// The files that aren't there, or that aren't maps, are left out.
    /// - Parameter limit: Of the tiles that stay in memory, bytes.
    public init(_ files: [URL], limit: Int = 5 << 20) {
        archives = files.compactMap(MapArchive.init)
        self.limit = limit
    }

    /// All files of maps in a folder. None when there is no such folder.
    public static func files(in folder: URL) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "pmtiles" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    public var isEmpty: Bool { archives.isEmpty }
    /// How far out and how close there are tiles anywhere. Nil without any file.
    public var zooms: ClosedRange<Int>? {
        guard let least = archives.map(\.zooms.lowerBound).min(), let most = archives.map(\.zooms.upperBound).max()
        else { return nil }
        return least...most
    }
    /// How much the tiles in memory take, bytes.
    public var bytes: Int { memory.withLock(\.bytes) }

    /// The closest tile there is for this square. It reads from the disk, so never on the main thread.
    public func tile(for id: MapTileID) -> Found? {
        guard let zooms, id.zoom >= zooms.lowerBound else { return nil }
        for zoom in (zooms.lowerBound...min(id.zoom, zooms.upperBound)).reversed() {
            if let found = read(id.parent(at: zoom)) { return found }
        }
        return nil
    }

    /// Whether anything is there for exactly this square.
    public func has(_ id: MapTileID) -> Bool { archives.contains { $0.has(id) } }

    /// Lets go of what can be read again.
    public func forget() {
        memory.withLock { memory in (memory.tiles, memory.bytes) = ([], 0) }
    }

    private func read(_ id: MapTileID) -> Found? {
        let known = memory.withLock { memory -> (tile: Found?, isDamaged: Bool) in
            guard let index = memory.tiles.lastIndex(where: { $0.id == id }) else {
                return (nil, memory.damaged.contains(id))
            }
            memory.tiles.append(memory.tiles.remove(at: index))
            return (memory.tiles.last, false)
        }
        if known.isDamaged { return nil }
        if let tile = known.tile { return tile }
        var isThere = false
        // Regions that meet share some tiles, so where one is damaged another file can still have it.
        for archive in archives where archive.has(id) {
            isThere = true
            if let tile = archive.data(of: id).flatMap(MapTile.init) { return keep(Found(id: id, tile: tile)) }
        }
        if isThere { memory.withLock { memory in _ = memory.damaged.insert(id) } }
        return nil
    }

    private func keep(_ new: Found) -> Found {
        memory.withLock { memory in
            guard !memory.tiles.contains(where: { $0.id == new.id }) else { return }
            memory.tiles.append(new)
            memory.bytes += new.tile.bytes
            // The newest stays, however large it is.
            while memory.bytes > limit, memory.tiles.count > 1 { memory.bytes -= memory.tiles.removeFirst().tile.bytes }
        }
        return new
    }
}
