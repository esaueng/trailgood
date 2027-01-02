import Foundation
import Testing

@testable import TrailKit

/// Hills along the border of two regions, which both have.
@MainActor
struct SharedHillsTests {
    /// The terrain of the two regions whose maps the tests have, which meet, and a copy of the first.
    private func terrain(in folder: URL) throws -> [URL] {
        let maps = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "Pack/Maps", directoryHint: .isDirectory)
        let files = try FileManager.default.contentsOfDirectory(at: maps, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("terrain-") }.sorted { $0.path < $1.path }
        try #require(files.count == 2)
        let third = folder.appending(path: "terrain-third.pmtiles")
        try FileManager.default.copyItem(at: files[0], to: third)
        return files + [third]
    }

    @Test func eachTileIsOnTheMapOnceAndEachListIsReadOnce() throws {
        let folder = URL.temporaryDirectory.appending(path: "Hills-\(UUID())", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let files = try terrain(in: folder)
        var read: [URL] = []
        let hills = SharedHills(in: folder.appending(path: "Copies", directoryHint: .isDirectory)) { url in
            read.append(url)
            return try TileArchive.tiles(of: url)
        }
        func ids(_ files: [URL]) throws -> [UInt64] { try files.flatMap(TileArchive.tiles).map(\.id) }

        let all = hills.files(of: files)
        #expect(read.count == 3 && Set(read) == Set(files))
        #expect(try ids(all).count == Set(ids(files)).count && Set(ids(all)) == Set(ids(files)))
        #expect(all[0] == files[0] && all[1] != files[1])
        #expect(try TileArchive.tiles(of: all[2]).isEmpty)
        // They are there now.
        read = []
        #expect(hills.files(of: files) == all && read.isEmpty)
        // Without the last one, its copy goes, and the others stay as they are.
        #expect(hills.files(of: Array(files[..<2])) == Array(all[..<2]) && read.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: all[2].path))
        #expect(hills.files(of: files) == all && read.count == 3 && Set(read) == Set(files))
    }
}

/// Both looks of the map are in one style, so that it doesn't jump from one to the other.
@MainActor @Suite(.serialized)
struct MapStyleTests {
    private typealias Object = [String: Any]
    private static let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()

    private struct Style {
        let sources: [String: Object]
        let layers: [Object]
        var ids: [String] { layers.compactMap { $0["id"] as? String } }

        func layer(_ id: String) -> Object? { layers.first { $0["id"] as? String == id } }
        func isHidden(_ id: String) -> Bool { (layer(id)?["layout"] as? Object)?["visibility"] as? String == "none" }
        func text(_ id: String) throws -> String {
            let data = try JSONSerialization.data(
                withJSONObject: try #require(layer(id)), options: [.sortedKeys, .withoutEscapingSlashes])
            return try #require(String(bytes: data, encoding: .utf8))
        }
    }

    private static func map(_ region: String, contours: Bool = true) -> RegionMap.Files {
        func file(_ kind: String) -> URL { URL(filePath: "/nowhere/\(kind)-\(region).pmtiles") }
        return RegionMap.Files(
            region: region, basemap: file("basemap"), terrain: file("terrain"),
            contours: contours ? file("contours") : nil)
    }

    private func style(
        _ maps: [RegionMap.Files], detail: MapStyle.Detail = .full, isMetric: Bool = false, isMountain: Bool = false
    ) throws -> Style {
        MapStyle.assets = Self.root.appending(path: "App/Resources/MapAssets", directoryHint: .isDirectory)
        let ground = Ground(
            maps: maps, hasGaps: true, overview: URL(filePath: "/nowhere/overview.pmtiles"), isState: true)
        let url = try #require(
            MapStyle.url(of: ground, dark: false, detail: detail, isMetric: isMetric, isMountain: isMountain))
        let all = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? Object)
        return Style(
            sources: try #require(all["sources"] as? [String: Object]), layers: try #require(all["layers"] as? [Object])
        )
    }

    @Test func eachLookShowsItsOwnHills() throws {
        for isMountain in [false, true] {
            let style = try style([Self.map("straits")], isMountain: isMountain)
            let mountain = style.ids.filter(MapStyle.isMountain)
            for kind in ["color", "hills", "line", "strong", "height", "peak"] {
                #expect(mountain.contains { $0.hasPrefix("mountain-\(kind)") }, "\(kind)")
            }
            for id in style.ids {
                let isWanted = isMountain ? !MapStyle.isPlain(id) : !MapStyle.isMountain(id)
                #expect(style.isHidden(id) == !isWanted, "\(id)")
            }
            #expect(style.ids.contains(where: MapStyle.isPlain))
        }
    }

    @Test func smallMapsHaveNoneOfIt() throws {
        for detail in [MapStyle.Detail.small, .tiny] {
            let style = try style([Self.map("straits")], detail: detail)
            #expect(!style.ids.contains(where: MapStyle.isMountain))
            #expect(!style.ids.isEmpty)
        }
    }

    @Test func linesAreInTheUnitsOfTheHiker() throws {
        for (isMetric, unit, strong) in [(false, "ft", "100"), (true, "m", "50")] {
            let style = try style([Self.map("straits")], isMetric: isMetric)
            let id = try #require(style.ids.first { $0.hasPrefix("mountain-strong") })
            #expect(style.layer(id)?["source-layer"] as? String == unit)
            #expect(try style.text(id).contains(strong))
            let height = try #require(style.ids.first(where: MapStyle.isHeight))
            #expect(try style.text(height).contains("\" \(unit)\""))
            for id in style.ids {
                let text = try style.text(id)
                for place in ["{UNIT}", "{STRONG}", "{METRES}"] { #expect(!text.contains(place), "\(id)") }
            }
        }
    }

    /// The hills are there all the same.
    @Test func aMapWithoutLinesStillHasHills() throws {
        let style = try style([Self.map("straits", contours: false)], isMountain: true)
        #expect(!style.sources.keys.contains { $0.hasPrefix("contours") })
        #expect(!style.ids.contains { $0.hasPrefix("mountain-line") || MapStyle.isHeight($0) })
        #expect(style.ids.contains { $0.hasPrefix("mountain-hills") })
        #expect(style.ids.contains { $0.hasPrefix("mountain-color") })
    }

    /// A line in both files says so, and is left to the other one when that is there.
    @Test func neighborsDontDrawALineTwice() throws {
        func lines(_ maps: [RegionMap.Files]) throws -> [String] {
            let style = try style(maps)
            return try style.ids.filter { $0.hasPrefix("mountain-line") }.map(style.text)
        }
        #expect(try lines([Self.map("straits")]).allSatisfy { !$0.contains("also") })
        let both = try lines([Self.map("straits"), Self.map("northeast-michigan")])
        #expect(both.count == 2)
        #expect(both.first?.contains("|northeast-michigan|") == true && both.first?.contains("|straits|") == false)
        #expect(both.last?.contains("|straits|") == true && both.last?.contains("|northeast-michigan|") == false)
        // A neighbor without lines can't draw them.
        let one = try lines([Self.map("straits"), Self.map("northeast-michigan", contours: false)])
        #expect(one.count == 1 && one.allSatisfy { !$0.contains("also") })
    }

    @Test func namesLieOverHeights() throws {
        let style = try style([Self.map("straits")])
        let height = try #require(style.ids.lastIndex(where: MapStyle.isHeight))
        let name = try #require(style.ids.firstIndex { $0.hasPrefix("name-") })
        #expect(height < name)
    }

    /// The coarse map goes on around the state, as one file, which is made once.
    @Test func theCoarseMapHasItsSurroundings() throws {
        MapStyle.assets = Self.root.appending(path: "App/Resources/MapAssets", directoryHint: .isDirectory)
        let folder = URL.temporaryDirectory.appending(path: "Overview-\(UUID())", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: folder) }
        let trails = Self.root.appending(path: "Pack/Trails", directoryHint: .isDirectory)
        let overview = try #require(
            try FileManager.default.contentsOfDirectory(at: trails, includingPropertiesForKeys: nil)
                .first { $0.lastPathComponent.hasPrefix("overview-") })
        let all = MapStyle.withSurroundings(overview, in: folder)
        #expect(all != overview && MapStyle.withSurroundings(overview, in: folder) == all)
        let (state, joined) = (try TileArchive.tiles(of: overview), try TileArchive.tiles(of: all))
        let more = try TileArchive.tiles(
            of: #require(MapStyle.assets).appending(path: "surroundings.pmtiles"))
        #expect(!more.isEmpty && Set(more.map(\.id)).isDisjoint(with: state.map(\.id)))
        #expect(joined.count == state.count + more.count)
        #expect(Set(joined.map(\.id)) == Set((state + more).map(\.id)))
        // Another edition has another one, and the old one goes.
        let newer = folder.appending(path: "../overview-\(UUID()).pmtiles").standardizedFileURL
        try FileManager.default.copyItem(at: overview, to: newer)
        defer { try? FileManager.default.removeItem(at: newer) }
        let next = MapStyle.withSurroundings(newer, in: folder)
        #expect(next != all && !FileManager.default.fileExists(atPath: all.path))
        // Without them the state alone is better than nothing.
        let none = URL(filePath: "/nowhere/overview.pmtiles")
        #expect(MapStyle.withSurroundings(none, in: folder) == none)
    }
}
