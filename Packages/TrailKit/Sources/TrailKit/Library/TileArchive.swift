import Foundation
import WaterKit

/// The list of tiles in a PMTiles file, as far as it takes to leave some out.
///
/// The elevation of two regions that meet has the same tiles along their border. On one map each would be drawn twice there,
/// and its hills would be twice as dark.
public enum TileArchive {
    /// Copies `archive`, whose list is `tiles`, to `copy` without the tiles in `known`. What is in the tiles isn't touched:
    /// where the disk can share the files, the copy takes no room.
    ///
    /// - Returns: How many tiles were left out. With none there is no copy.
    @discardableResult
    public static func copy(_ archive: URL, _ tiles: [Tile], to copy: URL, without known: Set<UInt64>) throws -> Int {
        let kept = tiles.filter { !known.contains($0.id) }
        guard kept.count < tiles.count else { return 0 }
        try? FileManager.default.removeItem(at: copy)
        try FileManager.default.copyItem(at: archive, to: copy)
        let file = try FileHandle(forUpdating: copy)
        defer { try? file.close() }
        var head = try Header(file)
        let list = try Gzip.compress(packed(kept))
        // Shorter than the one that was there, or else behind everything.
        if list.count > head[.rootLength] { head[.root] = try file.seekToEnd() }
        try file.seek(toOffset: head[.root])
        try file.write(contentsOf: list)
        head[.rootLength] = UInt64(list.count)
        head[.leavesLength] = 0
        for count in [Header.Field.addressed, .entries, .contents] { head[count] = UInt64(kept.count) }
        try file.seek(toOffset: 0)
        try file.write(contentsOf: head.data)
        // It stays for as long as these trails, so it has to be whole after a restart too.
        try file.synchronize()
        return tiles.count - kept.count
    }

    /// Copies `archive` to `copy`, and adds the tiles of `more` that it lacks, whose bounds count from then on. Where the disk
    /// can share the files, the copy only takes room for what is new.
    public static func join(_ archive: URL, with more: URL, to copy: URL) throws {
        let own = try tiles(of: archive)
        let known = Set(own.map(\.id))
        let new = try tiles(of: more).filter { !known.contains($0.id) }
        let source = try FileHandle(forReadingFrom: more)
        defer { try? source.close() }
        let other = try Header(source)
        try? FileManager.default.removeItem(at: copy)
        try FileManager.default.copyItem(at: archive, to: copy)
        let file = try FileHandle(forUpdating: copy)
        defer { try? file.close() }
        var head = try Header(file)
        // Where a tile is counts from the first one of the archive.
        let end = try file.seekToEnd() - head[.tiles]
        try source.seek(toOffset: other[.tiles])
        guard let data = try source.readToEnd() else { throw LibraryProblem.damaged("tiles") }
        try file.write(contentsOf: data)
        head[.tilesLength] = end + UInt64(data.count)
        let all = own + new.map { Tile(id: $0.id, offset: $0.offset + end, length: $0.length) }
        let list = try Gzip.compress(packed(all.sorted { $0.id < $1.id }))
        head[.root] = try file.seekToEnd()
        try file.write(contentsOf: list)
        head[.rootLength] = UInt64(list.count)
        head[.leavesLength] = 0
        for count in [Header.Field.addressed, .entries, .contents] { head[count] = UInt64(all.count) }
        head.data.replaceSubrange(Header.bounds, with: other.data[Header.bounds])
        try file.seek(toOffset: 0)
        try file.write(contentsOf: head.data)
        // It stays for as long as these trails, so it has to be whole after a restart too.
        try file.synchronize()
    }

    /// Where a tile is, counted from the first.
    public struct Tile: Sendable, Equatable {
        /// Counts through all zooms, along a curve in each.
        public var id: UInt64
        var offset: UInt64
        var length: UInt64
    }

    private struct Header {
        enum Field: Int {
            case root = 8, rootLength = 16, leaves = 40, leavesLength = 48, tiles = 56, tilesLength = 64, addressed = 72,
                entries = 80, contents = 88
        }
        static let bounds = 102..<118
        var data: Data

        init(_ file: FileHandle) throws {
            try file.seek(toOffset: 0)
            data = try file.read(upToCount: 127) ?? Data()
            // Version 3, with its lists in gzip: all that TrailGood Data makes.
            guard data.count == 127, data.prefix(8) == Data("PMTiles\u{3}".utf8), data[97] == 2 else {
                throw LibraryProblem.damaged("tiles")
            }
        }

        subscript(field: Field) -> UInt64 {
            get { (0..<8).reduce(0) { $0 | UInt64(data[field.rawValue + $1]) << (8 * $1) } }
            set { for i in 0..<8 { data[field.rawValue + i] = UInt8(truncatingIfNeeded: newValue >> (8 * i)) } }
        }
    }

    public static func tiles(of archive: URL) throws -> [Tile] {
        let file = try FileHandle(forReadingFrom: archive)
        defer { try? file.close() }
        let head = try Header(file)
        func list(at offset: UInt64, _ length: UInt64) throws -> [Tile] {
            // Larger than any that a region has.
            guard length < 1 << 24 else { throw LibraryProblem.damaged("tiles") }
            try file.seek(toOffset: offset)
            let data = try file.read(upToCount: Int(length)) ?? Data()
            return try unpacked(Gzip.decompress(data, limit: 1 << 26)).flatMap { entry, run in
                run == 0
                    ? try list(at: head[.leaves] + entry.offset, entry.length)
                    : (0..<run).map { Tile(id: entry.id + $0, offset: entry.offset, length: entry.length) }
            }
        }
        return try list(at: head[.root], head[.rootLength])
    }

    /// The entries of a list, each with for how many tiles it is. For none, it is the place of another list.
    private static func unpacked(_ data: Data) throws -> [(entry: Tile, run: UInt64)] {
        var bytes = data.makeIterator()
        func number() throws -> UInt64 {
            var (value, shift) = (UInt64(0), UInt64(0))
            while let byte = bytes.next(), shift < 64 {
                value |= UInt64(byte & 0x7F) << shift
                if byte < 0x80 { return value }
                shift += 7
            }
            throw LibraryProblem.damaged("tiles")
        }
        let count = try number()
        guard count <= data.count else { throw LibraryProblem.damaged("tiles") }
        var last = UInt64(0)
        let ids = try (0..<count).map { _ in
            last &+= try number()
            return last
        }
        let runs = try ids.map { _ in try number() }
        let lengths = try ids.map { _ in try number() }
        var next = UInt64(0)
        let offsets = try lengths.map { length in
            // 0 is right behind the one before.
            let value = try number()
            let offset = value == 0 ? next : value - 1
            next = offset &+ length
            return offset
        }
        return ids.indices.map { (Tile(id: ids[$0], offset: offsets[$0], length: lengths[$0]), runs[$0]) }
    }

    private static func packed(_ tiles: [Tile]) -> Data {
        var data = Data()
        func add(_ value: UInt64) {
            var value = value
            while value >= 0x80 {
                data.append(UInt8(value & 0x7F | 0x80))
                value >>= 7
            }
            data.append(UInt8(value))
        }
        add(UInt64(tiles.count))
        var last = UInt64(0)
        for tile in tiles {
            add(tile.id - last)
            last = tile.id
        }
        for _ in tiles { add(1) }
        for tile in tiles { add(tile.length) }
        for (number, tile) in tiles.enumerated() {
            let isNext = number > 0 && tiles[number - 1].offset + tiles[number - 1].length == tile.offset
            add(isNext ? 0 : tile.offset + 1)
        }
        return data
    }
}
