import Foundation
import Testing
import WaterKit

@testable import TrailKit

struct TileArchiveTests {
    /// A list as TrailGood Data's tools write it: runs of the same tile, and offsets left out where one follows the other.
    private func list(_ entries: [(id: UInt64, run: UInt64, offset: UInt64, length: UInt64)]) throws -> Data {
        var data = Data()
        func add(_ value: UInt64) {
            var value = value
            while value >= 0x80 {
                data.append(UInt8(value & 0x7F | 0x80))
                value >>= 7
            }
            data.append(UInt8(value))
        }
        add(UInt64(entries.count))
        for (before, entry) in zip([0] + entries.map(\.id), entries) { add(entry.id - before) }
        for entry in entries { add(entry.run) }
        for entry in entries { add(entry.length) }
        for (number, entry) in entries.enumerated() {
            let before = number > 0 ? entries[number - 1] : nil
            add(before.map { $0.offset + $0.length == entry.offset } == true ? 0 : entry.offset + 1)
        }
        return try Gzip.compress(data)
    }

    private func archive(root: Data, leaves: Data = Data(), tiles: Data, in folder: URL, _ name: String) throws -> URL {
        var head = Data("PMTiles\u{3}".utf8)
        let about = try Gzip.compress(Data("{}".utf8))
        var offset = 127
        for part in [root, about, leaves, tiles] {
            for value in [offset, part.count] {
                withUnsafeBytes(of: UInt64(value).littleEndian) { head.append(contentsOf: $0) }
            }
            offset += part.count
        }
        head.append(Data(repeating: 0, count: 127 - head.count))
        head[97] = 2
        let url = folder.appending(path: name)
        try (head + root + about + leaves + tiles).write(to: url)
        return url
    }

    /// What is in each tile, read through the list.
    private func contents(_ url: URL) throws -> [UInt64: String] {
        let data = try Data(contentsOf: url)
        let start = (0..<8).reduce(0) { $0 | Int(data[56 + $1]) << (8 * $1) }
        return Dictionary(
            uniqueKeysWithValues: try TileArchive.tiles(of: url).map { tile in
                let from = start + Int(tile.offset)
                return (tile.id, String(decoding: data[from..<from + Int(tile.length)], as: UTF8.self))
            })
    }

    @Test func aCopyLacksOnlyTheTilesOfTheOthers() throws {
        let folder = try temporaryFolder()
        let tiles = Data("aabbbccdddd".utf8)
        // The second half is in a list of its own, and tiles 7 to 9 are all alike.
        let leaf = try list([(6, 1, 5, 2), (7, 3, 7, 4)])
        let first = try archive(
            root: list([(1, 1, 0, 2), (3, 1, 2, 3), (6, 0, 0, UInt64(leaf.count))]), leaves: leaf, tiles: tiles,
            in: folder, "first")
        #expect(try contents(first) == [1: "aa", 3: "bbb", 6: "cc", 7: "dddd", 8: "dddd", 9: "dddd"])
        let other = try archive(root: list([(3, 1, 0, 2), (8, 1, 2, 3)]), tiles: tiles, in: folder, "other")
        let third = try archive(root: list([(1, 1, 0, 2)]), tiles: tiles, in: folder, "third")
        let copy = folder.appending(path: "copy")
        let all = try TileArchive.tiles(of: first)
        func ids(_ urls: URL...) throws -> Set<UInt64> { Set(try urls.flatMap(TileArchive.tiles).map(\.id)) }
        #expect(try TileArchive.copy(first, all, to: copy, without: ids(other, third)) == 3)
        #expect(try contents(copy) == [6: "cc", 7: "dddd", 9: "dddd"])
        #expect(try contents(first).count == 6)
        // Again over the one that is there, and none when nothing is shared.
        #expect(try TileArchive.copy(first, all, to: copy, without: ids(third)) == 1)
        #expect(try contents(copy).count == 5)
        #expect(try TileArchive.copy(first, all, to: folder.appending(path: "none"), without: []) == 0)
        #expect(!FileManager.default.fileExists(atPath: folder.appending(path: "none").path))
    }

    /// The coarse map and what is around it. Its own tiles stay, also where the other one has the same.
    @Test func twoArchivesBecomeOne() throws {
        let folder = try temporaryFolder()
        let leaf = try list([(6, 1, 5, 2), (7, 3, 7, 4)])
        let state = try archive(
            root: list([(3, 1, 2, 3), (6, 0, 0, UInt64(leaf.count))]), leaves: leaf, tiles: Data("aabbbccdddd".utf8),
            in: folder, "state")
        let around = try archive(
            root: list([(1, 1, 0, 2), (3, 1, 2, 1), (8, 1, 3, 1), (20, 1, 4, 3)]), tiles: Data("xxyzwww".utf8),
            in: folder, "around")
        // The map only asks for tiles within the bounds of its file.
        var data = try Data(contentsOf: around)
        data.replaceSubrange(102..<118, with: Data(repeating: 9, count: 16))
        try data.write(to: around)
        let copy = folder.appending(path: "copy")
        for _ in 0..<2 {
            // Also over one that is there.
            try TileArchive.join(state, with: around, to: copy)
            #expect(try contents(copy) == [1: "xx", 3: "bbb", 6: "cc", 7: "dddd", 8: "dddd", 9: "dddd", 20: "www"])
            #expect(try Data(contentsOf: copy)[102..<118] == Data(repeating: 9, count: 16))
        }
        #expect(try contents(state) == [3: "bbb", 6: "cc", 7: "dddd", 8: "dddd", 9: "dddd"])
        // And one that is made can be read by whatever reads the first.
        #expect(try TileArchive.tiles(of: copy).map(\.id) == [1, 3, 6, 7, 8, 9, 20])
        #expect(throws: (any Error).self) {
            try TileArchive.join(state, with: folder.appending(path: "none"), to: folder.appending(path: "no"))
        }
    }

    @Test func somethingElseIsNoArchive() throws {
        let folder = try temporaryFolder()
        for (name, data) in [("empty", Data()), ("text", Data(repeating: 65, count: 500))] {
            let url = folder.appending(path: name)
            try data.write(to: url)
            #expect(throws: LibraryProblem.self) { try TileArchive.tiles(of: url) }
        }
    }
}
