import Foundation
import Synchronization
import WaterKit

/// A file with the tiles of a map (PMTiles, version 3), read by place: only its list of tiles is in memory, from the first tile
/// that is looked for where the file has any. So one of a region far away costs no more than its head.
///
/// Whatever is in the file, nothing here stops the app. It can be cut off, damaged or made to do harm, and then a tile that can't be
/// read isn't there. All places in the file have 64 bits, as an `Int` has only 32 on some watches.
public final class MapArchive: Sendable {
    /// Of a list, packed and unpacked, bytes. A region has some 10 KB.
    private static let largestList = (packed: 1 << 19, unpacked: 1 << 22)
    /// Entries of a list. A region has some 4,000.
    static let mostEntries = 100_000
    /// Of a tile, bytes. The largest there is has 110 KB, and 172 KB unpacked.
    static let largestTile = (packed: 1 << 20, unpacked: 1 << 20)
    /// Lists that lead to lists, no deeper than the format allows.
    private static let deepest = 4
    /// How many of the lists that the first one leads to stay in memory.
    private static let keptLists = 2

    public let zooms: ClosedRange<Int>
    public let url: URL
    /// Stays open. So a file that another one takes the place of, or that is removed, can be read to the end of the map.
    private let file: FileHandle
    private let size: UInt64
    private let lists: UInt64
    private let tiles: UInt64
    /// Where there are tiles, from the upper left corner to the lower right one. Nil when the file doesn't say.
    private let area: (least: WorldPoint, most: WorldPoint)?
    /// Where the first list is.
    private let start: (offset: UInt64, length: UInt64)
    private enum First { case unread, read(List), damaged }
    private let first = Mutex(First.unread)
    private let others = Mutex<[(offset: UInt64, list: List)]>([])

    /// Nil when it isn't there, or isn't such a file.
    /// - Parameter readsLater: The list is only looked at when it is needed. One that is damaged is then a file without tiles.
    public init?(_ url: URL, readsLater: Bool = false) {
        guard let file = try? FileHandle(forReadingFrom: url), let size = try? file.seekToEnd(),
            let head = Self.read(file, size: size, at: 0, 127), head.prefix(8) == Data("PMTiles\u{3}".utf8),
            // Both the lists and the tiles in gzip, and vector tiles. All that our maps have.
            head[97] == 2, head[98] == 2, head[99] == 1
        else { return nil }
        func number(_ start: Int) -> UInt64 { (0..<8).reduce(0) { $0 | UInt64(head[start + $1]) << UInt64(8 * $1) } }
        let (least, most) = (Int(head[100]), Int(head[101]))
        guard least <= most, most <= MapTileID.closest else { return nil }
        (self.url, self.file, self.size, zooms) = (url, file, size, least...most)
        (lists, tiles, start) = (number(40), number(56), (number(8), number(16)))
        func degrees(_ start: Int) -> Double {
            let bits = (0..<4).reduce(UInt32(0)) { $0 | UInt32(head[start + $1]) << UInt32(8 * $1) }
            return Double(Int32(bitPattern: bits)) / 1e7
        }
        area = Self.area(west: degrees(102), south: degrees(106), east: degrees(110), north: degrees(114))
        if !readsLater, list() == nil { return nil }
    }

    /// A little more than the file says, 40 m, as its numbers are rounded.
    private static func area(
        west: Double, south: Double, east: Double, north: Double
    ) -> (least: WorldPoint, most: WorldPoint)? {
        guard west < east, south < north, west >= -180, east <= 180, south >= -90, north <= 90 else { return nil }
        let least = WorldPoint(Coordinate(latitude: north, longitude: west))
        let most = WorldPoint(Coordinate(latitude: south, longitude: east))
        return (WorldPoint(x: least.x - 1e-6, y: least.y - 1e-6), WorldPoint(x: most.x + 1e-6, y: most.y + 1e-6))
    }

    /// Whether it can have the tile, by its zooms and where it is. That reads nothing.
    func mayHave(_ tile: MapTileID) -> Bool {
        guard zooms.contains(tile.zoom) else { return false }
        guard let area else { return true }
        let (corner, width) = (tile.corner, tile.width)
        return corner.x <= area.most.x && corner.x + width >= area.least.x && corner.y <= area.most.y
            && corner.y + width >= area.least.y
    }

    /// The first list. Nil when it can't be read, and then it isn't tried again.
    private func list() -> List? {
        first.withLock { first in
            if case .unread = first {
                first = Self.list(file, size: size, at: start.offset, start.length).map(First.read) ?? .damaged
            }
            if case .read(let list) = first { return list }
            return nil
        }
    }

    /// Lets go of the lists. They are read again when they are needed.
    func forget() {
        first.withLock { if case .read = $0 { $0 = .unread } }
        others.withLock { $0 = [] }
    }

    /// A tile, unpacked. Nil when it isn't in the file or can't be read.
    public func data(of tile: MapTileID) -> Data? {
        guard mayHave(tile), let place = place(of: tile.number) else { return nil }
        let (start, isTooFar) = tiles.addingReportingOverflow(place.offset)
        guard !isTooFar, place.length <= UInt32(Self.largestTile.packed),
            let packed = Self.read(file, size: size, at: start, Int(place.length))
        else { return nil }
        return try? Gzip.decompress(packed, limit: Self.largestTile.unpacked)
    }

    /// Whether the file lists it. It can still be damaged.
    public func has(_ tile: MapTileID) -> Bool { mayHave(tile) && place(of: tile.number) != nil }

    private func place(of number: UInt64) -> (offset: UInt64, length: UInt32)? {
        guard var list = list() else { return nil }
        for _ in 0..<Self.deepest {
            guard let index = list.last(upTo: number) else { return nil }
            let entry = list.entries[index]
            if entry.run > 0 {
                return number - entry.number < UInt64(entry.run) ? (entry.offset, entry.length) : nil
            }
            guard let next = self.list(at: entry.offset, UInt64(entry.length)) else { return nil }
            list = next
        }
        return nil
    }

    private func list(at offset: UInt64, _ length: UInt64) -> List? {
        if let known = others.withLock({ $0.first { $0.offset == offset }?.list }) { return known }
        let (start, isTooFar) = lists.addingReportingOverflow(offset)
        guard !isTooFar, let list = Self.list(file, size: size, at: start, length) else { return nil }
        others.withLock { others in
            others.append((offset, list))
            if others.count > Self.keptLists { others.removeFirst() }
        }
        return list
    }

    private static func list(_ file: FileHandle, size: UInt64, at offset: UInt64, _ length: UInt64) -> List? {
        guard length <= UInt64(largestList.packed), let packed = read(file, size: size, at: offset, Int(length)),
            let data = try? Gzip.decompress(packed, limit: largestList.unpacked)
        else { return nil }
        return try? List(data)
    }

    /// Reads without a common place in the file, so from any thread. Nil unless all of it is there. The file isn't mapped into
    /// memory: the app would be stopped if a mapped one got shorter.
    private static func read(_ file: FileHandle, size: UInt64, at offset: UInt64, _ count: Int) -> Data? {
        guard count > 0, offset <= size, UInt64(count) <= size - offset, let start = off_t(exactly: offset) else {
            return nil
        }
        var data = Data(count: count)
        let isWhole = data.withUnsafeMutableBytes { bytes in
            var done = 0
            while done < count {
                let got = pread(
                    file.fileDescriptor, bytes.baseAddress?.advanced(by: done), count - done, start + off_t(done))
                if got < 0, errno == EINTR { continue }
                guard got > 0 else { return false }
                done += got
            }
            return true
        }
        return isWhole ? data : nil
    }

    /// Where the tiles are, or other lists of them.
    struct List: Sendable {
        struct Entry: Sendable, Equatable {
            var number: UInt64
            var offset: UInt64
            var length: UInt32
            /// For how many tiles it is. For none, it is the place of another list.
            var run: UInt32
        }
        private(set) var entries: [Entry]

        init(_ data: Data) throws(MapDamage) {
            entries = try data.withUnsafeBytes { bytes throws(MapDamage) in
                var bytes = MapBytes(bytes)
                // Each takes four bytes at least.
                let count = try bytes.count(upTo: min(MapArchive.mostEntries, data.count / 4))
                var entries = [Entry](repeating: Entry(number: 0, offset: 0, length: 0, run: 0), count: count)
                var last: UInt64 = 0
                for i in 0..<count {
                    let (next, isTooLarge) = last.addingReportingOverflow(try bytes.number())
                    // In order, and none twice, or a search would not find them.
                    guard !isTooLarge, i == 0 || next > last else { throw MapDamage() }
                    (entries[i].number, last) = (next, next)
                }
                for i in 0..<count { entries[i].run = try bytes.small() }
                for i in 0..<count { entries[i].length = try bytes.small() }
                for i in 0..<count {
                    let value = try bytes.number()
                    if value > 0 {
                        entries[i].offset = value - 1
                    } else {
                        // Right behind the one before.
                        guard i > 0 else { throw MapDamage() }
                        let (next, isTooLarge) = entries[i - 1].offset.addingReportingOverflow(
                            UInt64(entries[i - 1].length))
                        guard !isTooLarge else { throw MapDamage() }
                        entries[i].offset = next
                    }
                }
                return entries
            }
        }

        /// The last entry whose number isn't larger.
        func last(upTo number: UInt64) -> Int? {
            var (low, high) = (0, entries.count)
            while low < high {
                let middle = low + (high - low) / 2
                if entries[middle].number <= number { low = middle + 1 } else { high = middle }
            }
            return low > 0 ? low - 1 : nil
        }
    }
}

/// What is in a file of the map isn't what it should be.
struct MapDamage: Error {}

/// Reads the numbers of such a file one after the other, and never past its end.
struct MapBytes {
    private let bytes: UnsafeRawBufferPointer
    private(set) var at: Int
    private let end: Int

    init(_ bytes: UnsafeRawBufferPointer) { (self.bytes, at, end) = (bytes, 0, bytes.count) }

    /// Only a part. It has to be one of `part`.
    private init(_ bytes: UnsafeRawBufferPointer, _ range: Range<Int>) {
        (self.bytes, at, end) = (bytes, range.lowerBound, range.upperBound)
    }

    var isAtEnd: Bool { at >= end }
    var left: Int { end - at }

    /// Seven bits in each byte, the lowest first.
    @inline(__always)
    mutating func number() throws(MapDamage) -> UInt64 {
        guard at < end else { throw MapDamage() }
        let first = bytes[at]
        at += 1
        if first < 0x80 { return UInt64(first) }
        var value = UInt64(first & 0x7F)
        var shift: UInt64 = 7
        while at < end, shift < 64 {
            let byte = bytes[at]
            at += 1
            value |= UInt64(byte & 0x7F) << shift
            if byte < 0x80 { return value }
            shift += 7
        }
        throw MapDamage()
    }

    mutating func small() throws(MapDamage) -> UInt32 {
        guard let value = UInt32(exactly: try number()) else { throw MapDamage() }
        return value
    }

    /// Of something that there can't be more of than `most`.
    mutating func count(upTo most: Int) throws(MapDamage) -> Int {
        let value = try number()
        guard value <= UInt64(most) else { throw MapDamage() }
        return Int(value)
    }

    /// The next piece, which begins with its length.
    mutating func part() throws(MapDamage) -> MapBytes {
        let length = try number()
        // Of what is left behind the length itself.
        guard length <= UInt64(left) else { throw MapDamage() }
        let start = at
        at += Int(length)
        return MapBytes(bytes, start..<at)
    }

    /// The next field of a protocol buffer: what it is, and what kind of value comes.
    mutating func field() throws(MapDamage) -> (id: UInt64, kind: UInt8) {
        let value = try number()
        return (value >> 3, UInt8(value & 7))
    }

    mutating func skip(_ kind: UInt8) throws(MapDamage) {
        switch kind {
        case 0: _ = try number()
        case 1: try jump(8)
        case 2: _ = try part()
        case 5: try jump(4)
        default: throw MapDamage()
        }
    }

    private mutating func jump(_ count: Int) throws(MapDamage) {
        guard left >= count else { throw MapDamage() }
        at += count
    }

    /// What is left, as text.
    var text: String { String(decoding: bytes[at..<end], as: UTF8.self) }

    func isText(_ other: StaticString) -> Bool {
        left == other.utf8CodeUnitCount
            && UnsafeRawBufferPointer(start: other.utf8Start, count: other.utf8CodeUnitCount).elementsEqual(
                bytes[at..<end])
    }
}
