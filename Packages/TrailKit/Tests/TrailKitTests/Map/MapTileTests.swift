import Foundation
import Testing

@testable import TrailKit

struct MapTileTests {
    private func tile(_ layers: Data...) -> MapTile? { MapTile(layers.reduce(Data(), +)) }

    @Test func itReadsWhatIsInATile() throws {
        let tile = try #require(
            tile(
                MadeUpMap.layer("land", [.init(kind: "wood", shape: 3, parts: [[(0, 0), (100, 0), (100, -50)]])]),
                MadeUpMap.layer(
                    "roads",
                    [
                        .init(
                            kind: "highway", name: "I 75", shape: 2, parts: [[(-64, 5), (2100, 5)], [(1, 2), (3, 4)]]),
                        .init(kind: "path", shape: 2, parts: [[(7, 7), (8, 9)]]),
                    ]),
                MadeUpMap.layer("places", [.init(kind: "city", name: "Alpena", rank: 9, shape: 1, parts: [[(5, 6)]])])))
        #expect(tile.extent == 2048)
        #expect(tile.features.map(\.kind) == [.wood, .highway, .path, .city])
        #expect(tile.features.map(\.shape) == [.areas, .lines, .lines, .points])
        #expect(tile.features.map { $0.name.map { tile.names[Int($0)] } } == [nil, "I 75", nil, "Alpena"])
        #expect(tile.features.map(\.rank) == [nil, nil, nil, 9])
        func points(_ part: Int) -> [SIMD2<Int16>] {
            let range = tile.parts[part].points
            return Array(tile.points[Int(range.lowerBound)..<Int(range.upperBound)])
        }
        // An area ends where it begins.
        #expect(points(0) == [SIMD2(0, 0), SIMD2(100, 0), SIMD2(100, -50), SIMD2(0, 0)])
        #expect((tile.parts[0].least, tile.parts[0].most) == (SIMD2(0, -50), SIMD2(100, 0)))
        #expect(tile.features[1].parts == 1..<3)
        #expect(points(1) == [SIMD2(-64, 5), SIMD2(2100, 5)])
        #expect(points(2) == [SIMD2(1, 2), SIMD2(3, 4)])
        #expect(points(4) == [SIMD2(5, 6)])
    }

    /// Files of later can have more in them.
    @Test func whatItDoesntKnowIsLeftOut() throws {
        let tile = try #require(
            tile(
                MadeUpMap.layer(
                    "pois",
                    [
                        .init(kind: "volcano", name: "New", shape: 1, parts: [[(1, 1)]]),
                        .init(kind: "lake", name: "Long Lake", shape: 1, parts: [[(2, 2)]]),
                        .init(kind: "park", name: "Hartwick Pines State Park", shape: 1, parts: [[(3, 3)]]),
                    ]),
                MadeUpMap.layer("heights", [.init(kind: "line", shape: 2, parts: [[(1, 1), (2, 2)]])], extent: 4096)))
        #expect(tile.features.map(\.kind) == [.lakeName, .parkName])
    }

    @Test func anEmptyTileIsATile() throws {
        #expect(try #require(MapTile(Data())).features.isEmpty)
        #expect(try #require(tile(MadeUpMap.layer("land", []))).features.isEmpty)
    }

    @Test func whatIsTooShortToDrawIsLeftOut() throws {
        let tile = try #require(
            tile(
                MadeUpMap.layer(
                    "roads",
                    [
                        .init(kind: "minor", shape: 2, parts: [[(1, 1)]]),
                        .init(kind: "major", shape: 2, parts: [[(1, 1)], [(2, 2), (3, 3)]]),
                    ])))
        #expect(tile.features.map(\.kind) == [.major])
        #expect(tile.parts.count == 1 && tile.points.count == 2)
    }

    // MARK: Damage

    /// A layer with one feature of this shape.
    private func shaped(_ type: UInt64, _ values: [UInt64], tags: [UInt64] = [0, 0]) -> Data {
        MadeUpMap.field(
            3,
            MadeUpMap.field(1, Data("roads".utf8))
                + MadeUpMap.field(
                    2,
                    MadeUpMap.field(2, MadeUpMap.numbers(tags)) + MadeUpMap.field(3, type)
                        + MadeUpMap.field(4, MadeUpMap.numbers(values)))
                + MadeUpMap.field(3, Data("k".utf8)) + MadeUpMap.field(4, MadeUpMap.field(1, Data("minor".utf8)))
                + MadeUpMap.field(5, 2048))
    }

    @Test func numbersThatDontFitDontStopIt() {
        // All of them would be more than an Int has on a watch, or go past the end.
        let most = UInt64.max
        #expect(MapTile(shaped(2, [9, 2, 2, 10, 4, 4])) != nil)
        #expect(MapTile(shaped(2, [9, 2, 2, most, 4, 4])) == nil)
        #expect(MapTile(shaped(2, [most << 3 | 1, 2, 2])) == nil)
        #expect(MapTile(shaped(2, [UInt64(1) << 35 | 1, 2, 2])) == nil)
        #expect(MapTile(shaped(2, [9, 2, 2, 10, 4, 4], tags: [0, most])) == nil)
        #expect(MapTile(shaped(2, [9, 2, 2, 10, 4, 4], tags: [most, 0])) == nil)
        #expect(MapTile(shaped(2, [9, 2, 2, 10, 4, 4], tags: [0])) == nil)
        // On from nowhere, closed before it began, and a command that there isn't.
        #expect(MapTile(shaped(2, [10, 4, 4])) == nil)
        #expect(MapTile(shaped(3, [15])) == nil)
        #expect(MapTile(shaped(2, [9, 2, 2, 11, 4, 4])) == nil)
        for extent in [0, 1, most] {
            #expect(MapTile(MadeUpMap.layer("land", [], extent: extent)) == nil)
        }
    }

    @Test func aPointFarOutsideStaysFarOutside() throws {
        // Each step is as far as 32 bits go, so that adding them up runs over.
        let far = UInt64(UInt32.max) - 1
        let tile = try #require(MapTile(shaped(2, [9, far, far, 26, far, far, far, far, 2, 2])))
        #expect(tile.points.count == 4)
        #expect(tile.points.first == SIMD2(.max, .max))
    }

    @Test func moreThanThereCanBeIsntRead() {
        let many = 60_001
        let points: [UInt64] = (0..<many).flatMap { _ in [9, 2, 2] as [UInt64] }
        #expect(MapTile(shaped(1, points)) == nil)
        let long: [UInt64] = [9, 2, 2, UInt64(300_000) << 3 | 2] + Array(repeating: 2, count: 600_000)
        #expect(MapTile(shaped(2, long)) == nil)
        let layers = (0..<40).reduce(into: Data()) { data, _ in data += MadeUpMap.layer("land", []) }
        #expect(MapTile(layers) == nil)
    }

    @Test func noTileThatIsCutOffOrDamagedStopsIt() throws {
        let archive = try #require(MapArchive(MapFilesTests.fixture))
        let whole = try #require(archive.data(of: MapTileID(zoom: 12, at: MapFilesTests.place)))
        #expect(MapTile(whole) != nil)
        for end in stride(from: 0, to: whole.count, by: 7) { check(MapTile(whole.prefix(end))) }
        var damage = Damage(state: 1)
        for _ in 0..<4000 {
            var data = whole
            for _ in 0..<Int.random(in: 1...6, using: &damage) {
                data[Int.random(in: 0..<data.count, using: &damage)] = UInt8.random(in: 0...255, using: &damage)
            }
            check(MapTile(data))
        }
        for _ in 0..<2000 {
            let count = Int.random(in: 1...400, using: &damage)
            check(MapTile(Data((0..<count).map { _ in UInt8.random(in: 0...255, using: &damage) })))
        }
    }

    /// Whoever draws it goes by these places without looking.
    private func check(_ tile: MapTile?) {
        guard let tile else { return }
        for feature in tile.features {
            #expect(feature.parts.lowerBound >= 0 && Int(feature.parts.upperBound) <= tile.parts.count)
            if let name = feature.name { #expect(tile.names.indices.contains(Int(name))) }
        }
        for part in tile.parts {
            #expect(part.points.lowerBound >= 0 && Int(part.points.upperBound) <= tile.points.count)
            #expect(!part.points.isEmpty)
        }
    }
}
