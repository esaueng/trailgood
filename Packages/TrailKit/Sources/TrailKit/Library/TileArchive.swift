import Foundation
import WaterKit

/// The list of tiles in a PMTiles file, as far as it takes to leave some out.
///
/// The elevation of two regions that meet has the same tiles along their border. On one map each would be drawn twice there,
/// and its hills would be twice as dark.
public enum TileArchive {
    /// Copies `archive` to `copy` without the tiles that any of `others` has. What is in the tiles isn't touched: where the
    /// disk can share the files, the copy takes no room.
    ///
    /// - Returns: How many tiles were left out. With none there is no copy.
    @discardableResult
    public static func copy(_ archive: URL, to copy: URL, without others: [URL]) throws -> Int {
        let tiles = try Self.tiles(of: archive)
        let known = try others.reduce(into: Set<UInt64>()) { known, url in
            for tile in try Self.tiles(of: url) { known.insert(tile.id) }
        }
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
        return tiles.count - kept.count
    }

    /// Where a tile is, counted from the first.
    struct Tile: Equatable {
        /// Counts through all zooms, along a curve in each.
        var id: UInt64
        var offset: UInt64
        var length: UInt64
    }

    private struct Header {
        enum Field: Int {
            case root = 8, rootLength = 16, leaves = 40, leavesLength = 48, addressed = 72, entries = 80, contents = 88
        }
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

    static func tiles(of archive: URL) throws -> [Tile] {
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
