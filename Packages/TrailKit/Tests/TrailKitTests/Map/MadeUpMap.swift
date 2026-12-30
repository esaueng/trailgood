import Foundation
import WaterKit

@testable import TrailKit

/// Writes what the maps for the watch are made of, also what no tool would write.
enum MadeUpMap {
    /// A number as these files have them: seven bits in each byte.
    static func number(_ value: UInt64) -> Data {
        var (value, data) = (value, Data())
        while value >= 0x80 {
            data.append(UInt8(value & 0x7F | 0x80))
            value >>= 7
        }
        data.append(UInt8(value))
        return data
    }

    static func field(_ id: UInt64, _ value: UInt64) -> Data { number(id << 3) + number(value) }
    static func field(_ id: UInt64, _ value: Data) -> Data {
        number(id << 3 | 2) + number(UInt64(value.count)) + value
    }
    static func numbers(_ values: [UInt64]) -> Data { values.reduce(into: Data()) { $0 += number($1) } }

    // MARK: Tiles

    struct Thing {
        var kind: String
        var name: String?
        var rank: UInt64?
        /// 1 points, 2 lines, 3 areas.
        var shape: UInt64
        var parts: [[(Int32, Int32)]]
    }

    static func shape(_ parts: [[(Int32, Int32)]], isArea: Bool = false) -> [UInt64] {
        var (values, x, y): ([UInt64], Int32, Int32) = ([], 0, 0)
        func add(_ point: (Int32, Int32)) {
            for step in [point.0 &- x, point.1 &- y] {
                values.append(UInt64(UInt32(bitPattern: step << 1 ^ step >> 31)))
            }
            (x, y) = point
        }
        for part in parts {
            values.append(1 << 3 | 1)
            add(part[0])
            if part.count > 1 {
                values.append(UInt64(part.count - 1) << 3 | 2)
                part.dropFirst().forEach(add)
            }
            if isArea { values.append(1 << 3 | 7) }
        }
        return values
    }

    static func layer(_ name: String, _ things: [Thing], extent: UInt64 = 2048) -> Data {
        var (features, values) = (Data(), Data())
        var count: UInt64 = 0
        func value(_ data: Data) -> UInt64 {
            values += field(4, data)
            count += 1
            return count - 1
        }
        for thing in things {
            var tags = [0, value(field(1, Data(thing.kind.utf8)))]
            if let name = thing.name { tags += [1, value(field(1, Data(name.utf8)))] }
            if let rank = thing.rank { tags += [2, value(field(5, rank))] }
            features += field(
                2,
                field(2, numbers(tags)) + field(3, thing.shape)
                    + field(4, numbers(shape(thing.parts, isArea: thing.shape == 3))))
        }
        let keys = ["k", "n", "r"].reduce(into: Data()) { $0 += field(3, Data($1.utf8)) }
        return field(3, field(15, 2) + field(1, Data(name.utf8)) + features + keys + values + field(5, extent))
    }

    // MARK: Files

    struct Entry {
        var number: UInt64
        var run: UInt64 = 1
        var offset: UInt64
        var length: UInt64
    }

    static func list(_ entries: [Entry]) -> Data {
        var data = number(UInt64(entries.count))
        for (before, entry) in zip([0] + entries.map(\.number), entries) { data += number(entry.number &- before) }
        for entry in entries { data += number(entry.run) }
        for entry in entries { data += number(entry.length) }
        for (index, entry) in entries.enumerated() {
            let before = index > 0 ? entries[index - 1] : nil
            data += number(before.map { $0.offset &+ $0.length == entry.offset } == true ? 0 : entry.offset &+ 1)
        }
        return data
    }

    static func file(
        root: Data, lists: Data = Data(), tiles: Data, zooms: ClosedRange<UInt8>,
        change: (inout Data) -> Void = { _ in }
    ) -> Data {
        var head = Data("PMTiles\u{3}".utf8)
        var offset = 127
        for part in [root, Data(), lists, tiles] {
            for value in [offset, part.count] {
                withUnsafeBytes(of: UInt64(value).littleEndian) { head.append(contentsOf: $0) }
            }
            offset += part.count
        }
        head.append(Data(repeating: 0, count: 127 - head.count))
        (head[97], head[98], head[99], head[100], head[101]) = (2, 2, 1, zooms.lowerBound, zooms.upperBound)
        change(&head)
        return head + root + lists + tiles
    }

    /// A whole file with these tiles.
    static func file(_ tiles: [(id: MapTileID, tile: Data)]) throws -> Data {
        let tiles = tiles.sorted { $0.id.number < $1.id.number }
        var (entries, body) = ([Entry](), Data())
        for (id, tile) in tiles {
            let packed = try Gzip.compress(tile)
            entries.append(Entry(number: id.number, offset: UInt64(body.count), length: UInt64(packed.count)))
            body += packed
        }
        let zooms = tiles.map { UInt8($0.id.zoom) }
        return file(root: try Gzip.compress(list(entries)), tiles: body, zooms: zooms.min()!...zooms.max()!)
    }
}

/// Damage of any kind, but the same in every run.
struct Damage: RandomNumberGenerator {
    var state: UInt64

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var mixed = (state ^ (state >> 30)) &* 0xBF58_476D_1CE4_E5B9
        mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
        return mixed ^ (mixed >> 31)
    }
}
