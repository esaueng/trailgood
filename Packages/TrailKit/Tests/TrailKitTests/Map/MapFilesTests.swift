import Foundation
import Testing
import WaterKit

@testable import TrailKit

struct MapFilesTests {
    /// Six squares around the Tahquamenon Falls, one for each zoom from 8 to 13, as they are in the maps. `Fixtures/cut.py` cuts
    /// them. (c) OpenStreetMap contributors, Open Database License 1.0.
    static let fixture = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "Fixtures/around.pmtiles")
    static let place = WorldPoint(Coordinate(latitude: 46.57, longitude: -85.06))

    private func write(_ data: Data, _ name: String = "map.pmtiles", in folder: URL? = nil) throws -> URL {
        let url = try (folder ?? temporaryFolder()).appending(path: name)
        try data.write(to: url)
        return url
    }

    private func id(_ zoom: Int, _ x: Int32, _ y: Int32) throws -> MapTileID {
        try #require(MapTileID(zoom: zoom, x: x, y: y))
    }

    /// A tile that can be told from others by the name of its only place.
    private func tile(_ name: String) -> Data {
        MadeUpMap.layer("places", [.init(kind: "town", name: name, shape: 1, parts: [[(1, 1)]])])
    }

    // MARK: Which square

    @Test func squaresHaveTheNumbersOfPMTiles() throws {
        // From the specification of the format.
        #expect(try id(0, 0, 0).number == 0)
        #expect(try [id(1, 0, 0), id(1, 0, 1), id(1, 1, 1), id(1, 1, 0)].map(\.number) == [1, 2, 3, 4])
        #expect(try id(2, 0, 0).number == 5)
        #expect(try id(12, 3423, 1763).number == 19_078_479)
        #expect(MapTileID(zoom: 1, x: 2, y: 0) == nil)
        #expect(MapTileID(zoom: 3, x: 0, y: -1) == nil)
        #expect(MapTileID(zoom: 25, x: 0, y: 0) == nil)
        // The last one of all takes more than 32 bits.
        #expect(try id(24, (1 << 24) - 1, 0).number == (UInt64(1) << 50 - 1) / 3 - 1)
    }

    @Test func aPlaceIsInItsSquare() throws {
        let square = MapTileID(zoom: 13, at: Self.place)
        #expect(square.corner.x <= Self.place.x && Self.place.x < square.corner.x + square.width)
        #expect(square.corner.y <= Self.place.y && Self.place.y < square.corner.y + square.width)
        #expect(square.parent(at: 9) == MapTileID(zoom: 9, at: Self.place))
        #expect(square.parent(at: 20) == square)
        let back = Self.place.coordinate
        #expect(abs(back.latitude - 46.57) < 1e-9 && abs(back.longitude + 85.06) < 1e-9)
        for place in [WorldPoint(x: .nan, y: .infinity), WorldPoint(x: -3, y: 1e300)] {
            #expect(MapTileID(zoom: 24, x: 0, y: 0)?.zoom == MapTileID(zoom: 24, at: place).zoom)
        }
    }

    // MARK: Files

    @Test func itReadsTheMapsAsTheyAre() throws {
        let archive = try #require(MapArchive(Self.fixture))
        #expect(archive.zooms == 8...13)
        for zoom in 8...13 {
            let id = MapTileID(zoom: zoom, at: Self.place)
            #expect(archive.has(id))
            let tile = try #require(archive.data(of: id).flatMap(MapTile.init))
            #expect(tile.extent == 2048)
            #expect(tile.features.contains { $0.kind == .wood || $0.kind == .water })
        }
        #expect(archive.data(of: MapTileID(zoom: 13, at: WorldPoint(x: 0.1, y: 0.1))) == nil)
        #expect(archive.data(of: MapTileID(zoom: 14, at: Self.place)) == nil)
    }

    /// Large files have lists that lead to lists, and one entry for many squares that are alike, such as all water.
    @Test func itFindsSquaresThroughListsOfLists() throws {
        let packed = try ["a", "b", "c"].map { try Gzip.compress(tile($0)) }
        let lengths = packed.map { UInt64($0.count) }
        let first = try Gzip.compress(MadeUpMap.list([.init(number: 5, run: 4, offset: 0, length: lengths[0])]))
        let second = try Gzip.compress(
            MadeUpMap.list([
                .init(number: 10, offset: lengths[0], length: lengths[1]),
                .init(number: 12, run: 2, offset: lengths[0] + lengths[1], length: lengths[2]),
            ]))
        let root = try Gzip.compress(
            MadeUpMap.list([
                .init(number: 5, run: 0, offset: 0, length: UInt64(first.count)),
                .init(number: 10, run: 0, offset: UInt64(first.count), length: UInt64(second.count)),
            ]))
        let archive = try #require(
            MapArchive(
                write(
                    MadeUpMap.file(root: root, lists: first + second, tiles: packed.reduce(Data(), +), zooms: 2...2))))
        var names: [UInt64: String] = [:]
        for x in Int32(0)..<4 {
            for y in Int32(0)..<4 {
                let id = try id(2, x, y)
                names[id.number] = archive.data(of: id).flatMap(MapTile.init)?.names.first
                #expect(archive.has(id) == (names[id.number] != nil))
            }
        }
        #expect(names == [5: "a", 6: "a", 7: "a", 8: "a", 10: "b", 12: "c", 13: "c"])
    }

    @Test func aListThatLeadsToItselfEnds() throws {
        // It says that every square is in this same list.
        var root = Data()
        for _ in 0..<5 {
            root = try Gzip.compress(MadeUpMap.list([.init(number: 0, run: 0, offset: 0, length: UInt64(root.count))]))
        }
        let archive = try #require(
            MapArchive(write(MadeUpMap.file(root: root, lists: root, tiles: Data([1]), zooms: 0...9))))
        #expect(archive.data(of: try id(9, 1, 1)) == nil)
    }

    @Test func placesPastTheEndOfTheFileAreNoTiles() throws {
        let numbers: [UInt64] = [.max, .max - 1, 1 << 63, 1 << 32, UInt64(UInt32.max)]
        for offset in numbers {
            for length in [1, UInt64(UInt32.max)] {
                let root = try Gzip.compress(
                    MadeUpMap.list([.init(number: 0, run: 9, offset: offset &- 1, length: length)]))
                let archive = MapArchive(try write(MadeUpMap.file(root: root, tiles: Data([1, 2, 3]), zooms: 0...3)))
                #expect(archive?.data(of: try id(1, 0, 0)) == nil)
            }
        }
        // The places in the head of the file, one after the other.
        let good = try MadeUpMap.file([(id(0, 0, 0), tile("a"))])
        for field in 0..<11 {
            for number in numbers {
                var data = good
                withUnsafeBytes(of: number.littleEndian) { bytes in
                    data.replaceSubrange(8 + 8 * field..<16 + 8 * field, with: bytes)
                }
                let archive = MapArchive(try write(data))
                // Only where the lists and the tiles are matters.
                if [0, 1, 6].contains(field) { #expect(archive?.data(of: try id(0, 0, 0)) == nil) }
            }
        }
    }

    @Test func listsThatCantBeAreNoMap() throws {
        func isMap(_ list: Data) throws -> Bool {
            try MapArchive(write(MadeUpMap.file(root: Gzip.compress(list), tiles: Data([1]), zooms: 0...3))) != nil
        }
        #expect(try isMap(MadeUpMap.list([.init(number: 1, offset: 0, length: 1)])))
        // More of them than there are, more than there can be, two of the same, and none before the first.
        #expect(try !isMap(MadeUpMap.numbers([5, 1, 1, 1, 1])))
        #expect(try !isMap(MadeUpMap.numbers([.max])))
        #expect(try !isMap(MadeUpMap.numbers([UInt64(MapArchive.mostEntries) + 1]) + Data(count: 500_000)))
        #expect(try !isMap(MadeUpMap.numbers([2, 1, 0, 1, 1, 1, 1, 1, 1])))
        #expect(try !isMap(MadeUpMap.numbers([2, 1, .max, 1, 1, 1, 1, 1, 1])))
        #expect(try !isMap(MadeUpMap.numbers([1, 1, 1, 1, 0])))
        #expect(try !isMap(MadeUpMap.numbers([1, 1, 1 << 32, 1, 1])))
    }

    @Test func otherFilesAreNoMaps() throws {
        #expect(MapArchive(URL(filePath: "/dev/null/none")) == nil)
        #expect(MapArchive(try temporaryFolder()) == nil)
        #expect(MapArchive(try write(Data())) == nil)
        #expect(MapArchive(try write(Data("PMTiles\u{3}".utf8))) == nil)
        #expect(MapArchive(try write(Data(repeating: 7, count: 5000))) == nil)
        let good = try MadeUpMap.file([(id(0, 0, 0), tile("a"))])
        #expect(MapArchive(try write(good)) != nil)
        // Another version, another packing, pictures, and zooms that there aren't.
        for (place, value) in [(7, UInt8(2)), (97, 1), (98, 3), (99, 2), (101, 200), (100, 1)] {
            var data = good
            data[place] = value
            #expect(MapArchive(try write(data)) == nil)
        }
    }

    /// A small file can unpack to more than a watch has.
    @Test func aTileThatGrowsTooLargeIsntRead() throws {
        let limit = MapArchive.largestTile.unpacked
        for (count, isRead) in [(limit, true), (limit + 1, false), (60 << 20, false)] {
            let archive = try #require(MapArchive(write(MadeUpMap.file([(id(0, 0, 0), Data(count: count))]))))
            #expect((archive.data(of: try id(0, 0, 0)) != nil) == isRead)
        }
    }

    @Test func noFileThatIsCutOffOrDamagedStopsIt() throws {
        let whole = try Data(contentsOf: Self.fixture)
        let folder = try temporaryFolder()
        func readAll(_ data: Data) throws {
            let files = MapFiles([try write(data, in: folder)])
            for zoom in 8...13 { _ = files.tile(for: MapTileID(zoom: zoom, at: Self.place)) }
        }
        for end in stride(from: 0, to: whole.count, by: 499) { try readAll(whole.prefix(end)) }
        var damage = Damage(state: 2)
        for round in 0..<600 {
            var data = whole
            for _ in 0..<Int.random(in: 1...8, using: &damage) {
                // Half of the time in the head and the list, where it does the most harm.
                let end = round.isMultiple(of: 2) ? 200 : data.count
                data[Int.random(in: 0..<end, using: &damage)] = UInt8.random(in: 0...255, using: &damage)
            }
            try readAll(data)
        }
    }

    @Test func aFileThatGetsShorterWhileItIsOpenDoesntStopIt() throws {
        let url = try write(Data(contentsOf: Self.fixture))
        let archive = try #require(MapArchive(url))
        let id = MapTileID(zoom: 13, at: Self.place)
        #expect(archive.data(of: id) != nil)
        let file = try FileHandle(forWritingTo: url)
        try file.truncate(atOffset: 1000)
        #expect(archive.data(of: id) == nil)
    }

    // MARK: Several files as one

    @Test func whereATileIsMissingTheOneFartherOutIsThere() throws {
        let state = try write(MadeUpMap.file([(id(1, 0, 0), tile("far")), (id(2, 1, 1), tile("nearer"))]))
        let region = try write(MadeUpMap.file([(id(4, 5, 5), tile("close"))]))
        let files = MapFiles([state, region, URL(filePath: "/dev/null/none")])
        #expect(files.zooms == 1...4)
        func name(_ id: MapTileID) -> [String]? { files.tile(for: id).map { [$0.tile.names[0], "\($0.id.zoom)"] } }
        #expect(name(try id(4, 5, 5)) == ["close", "4"])
        #expect(name(try id(6, 21, 22)) == ["close", "4"])
        #expect(name(try id(4, 6, 5)) == ["nearer", "2"])
        #expect(name(try id(3, 0, 0)) == ["far", "1"])
        #expect(name(try id(3, 7, 7)) == nil)
        #expect(name(try id(0, 0, 0)) == nil)
        #expect(files.has(try id(4, 5, 5)))
        #expect(!files.has(try id(4, 6, 5)))
    }

    /// A file with one tile and what is around it in its head.
    private func region(_ id: MapTileID, _ name: String) throws -> Data {
        var data = try MadeUpMap.file([(id, tile(name))])
        let (corner, width) = (id.corner, id.width)
        let most = WorldPoint(x: corner.x + width, y: corner.y + width).coordinate
        let least = corner.coordinate
        for (place, degrees) in [
            (102, least.longitude), (106, most.latitude), (110, most.longitude), (114, least.latitude),
        ] {
            withUnsafeBytes(of: Int32(degrees * 1e7).littleEndian) { data.replaceSubrange(place..<place + 4, with: $0) }
        }
        return data
    }

    /// All of the state costs no more than the part of it that is on the screen.
    @Test func onlyTheListsThatAreNeededAreRead() throws {
        let ids = try (Int32(0)..<12).map { try id(5, 2 * $0, 7) }
        var urls: [URL] = []
        for (number, id) in ids.enumerated() { urls.append(try write(region(id, "\(number)"))) }
        let archives = urls.compactMap { MapArchive($0, readsLater: true) }
        #expect(archives.count == 12)
        // The head says where it has tiles, so nothing else is read for a place far away.
        for (archive, id) in zip(archives, ids) {
            #expect(archives.count { $0.mayHave(id) } == 1 && archive.mayHave(id) && archive.has(id))
        }
        let files = MapFiles(urls)
        for (number, id) in ids.enumerated() {
            #expect(files.tile(for: id)?.tile.names == ["\(number)"] && files.file(for: id) == urls[number])
        }
        // And again after their lists were let go of.
        files.forget()
        for (number, id) in ids.enumerated().reversed() { #expect(files.tile(for: id)?.tile.names == ["\(number)"]) }
    }

    /// One whose head is wrong can only have fewer tiles than it says, and one that says nothing is asked each time.
    @Test func aHeadThatIsWrongStopsNothing() throws {
        let id = try id(5, 9, 11)
        let good = try region(id, "good")
        for (place, value) in [(102, Int32.max), (106, .min), (110, 0), (114, -1)] {
            var data = good
            withUnsafeBytes(of: value.littleEndian) { data.replaceSubrange(place..<place + 4, with: $0) }
            let files = MapFiles([try write(data)])
            _ = files.tile(for: id)
            #expect(files.zooms == 5...5)
        }
        let silent = MapFiles([try write(MadeUpMap.file([(id, tile("silent"))]))])
        #expect(silent.tile(for: id)?.tile.names == ["silent"])
    }

    /// Its list is only looked at when it is needed. Then it is a file without tiles.
    @Test func aDamagedListIsNoReasonToMissTheRest() throws {
        let id = try id(5, 9, 11)
        let damaged = try write(MadeUpMap.file(root: Data([1, 2, 3]), tiles: Data([1]), zooms: 5...5))
        #expect(MapArchive(damaged) == nil)
        let files = MapFiles([damaged, try write(region(id, "good"))])
        #expect(files.tile(for: id)?.tile.names == ["good"] && files.file(for: id) != damaged)
    }

    /// The file is gone from the folder, or another one has its name, and the map that is open goes on.
    @Test func aFileThatIsReplacedIsReadToTheEnd() throws {
        let id = try id(5, 9, 11)
        let url = try write(region(id, "old"))
        let files = MapFiles([url])
        let next = try write(region(id, "new"))
        try FileManager.default.removeItem(at: url)
        #expect(files.tile(for: id)?.tile.names == ["old"])
        try FileManager.default.moveItem(at: next, to: url)
        files.forget()
        #expect(files.tile(for: id)?.tile.names == ["old"] && MapFiles([url]).tile(for: id)?.tile.names == ["new"])
    }

    @Test func aDamagedTileIsReadFromTheNextFileOrFromFartherOut() throws {
        let id = try id(3, 2, 2)
        let damaged = try MadeUpMap.file([(id, Data([0xFF, 0xFF])), (self.id(2, 1, 1), tile("farther"))])
        let good = try MadeUpMap.file([(id, tile("good"))])
        #expect(MapFiles([try write(damaged), try write(good)]).tile(for: id)?.tile.names == ["good"])
        let files = MapFiles([try write(damaged)])
        #expect(files.tile(for: id)?.tile.names == ["farther"])
        #expect(files.tile(for: id)?.tile.names == ["farther"])
    }

    @Test func onlySoManyTilesStayInMemory() throws {
        let line = (0..<1000).map { (Int32($0), Int32($0 % 7)) }
        let large = MadeUpMap.layer("roads", [.init(kind: "minor", shape: 2, parts: [line])])
        let ids = try (Int32(0)..<8).flatMap { x in try (Int32(0)..<8).map { try id(3, x, $0) } }
        let files = MapFiles([try write(MadeUpMap.file(ids.map { ($0, large) }))], limit: 20_000)
        for id in ids {
            #expect(files.tile(for: id)?.id == id)
            #expect(files.bytes <= 20_000)
        }
        #expect(files.bytes > 10_000)
        files.forget()
        #expect(files.bytes == 0)
        #expect(files.tile(for: ids[0]) != nil)
    }

    @Test func itTakesAllMapsOfAFolder() throws {
        let folder = try temporaryFolder()
        #expect(MapFiles.files(in: folder.appending(path: "None")).isEmpty)
        #expect(MapFiles([]).tile(for: try id(5, 1, 1)) == nil)
        for name in ["b.pmtiles", "a.pmtiles", "a.pmtiles.part", "notes.txt"] {
            _ = try write(Data(), name, in: folder)
        }
        #expect(MapFiles.files(in: folder).map(\.lastPathComponent) == ["a.pmtiles", "b.pmtiles"])
    }
}
