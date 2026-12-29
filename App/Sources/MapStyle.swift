import CryptoKit
import Foundation
import TrailKit

/// The map style with the places of the maps on this iPhone and the bundled fonts filled in.
@MainActor
enum MapStyle {
    /// How much a map shows. The small ones in lists only have the ground, and under 90 points no roads either.
    enum Detail: String {
        case full, small, tiny

        /// Starts of the ids of the layers left out, which `scripts/make-style.mjs` gives them.
        var without: [String] {
            switch self {
            case .full: []
            case .small: ["name-", "hills", "way-", "mountain-"]
            case .tiny: ["name-", "hills", "way-", "mountain-", "road"]
            }
        }
    }

    private struct Key: Hashable {
        var ground: Ground
        var dark: Bool
        var detail: Detail
        /// The height lines are every 10 m and not every 20 ft.
        var isMetric: Bool
        /// What can be seen from the first moment. After that the map changes it by itself, without another style.
        var isMountain: Bool
    }

    private static var urls: [Key: URL] = [:]
    private static let hills = SharedHills()

    /// The styles of both colors, the fonts and the signs.
    static var assets = Bundle.main.url(forResource: "MapAssets", withExtension: nil)

    /// Nil only when the app is damaged.
    static func url(
        of ground: Ground, dark: Bool, detail: Detail = .full, isMetric: Bool = false, isMountain: Bool = false
    ) -> URL? {
        let key = Key(ground: ground, dark: dark, detail: detail, isMetric: isMetric, isMountain: isMountain)
        if let url = urls[key] { return url }
        // Those of other maps can name files that are gone now.
        if ground.isState { urls = urls.filter { !$0.key.ground.isState || $0.key.ground == ground } }
        do {
            // Written once each time the app runs: iOS moves the app's folders on every update.
            let url = URL.temporaryDirectory.appending(path: "style-\(number).json")
            number += 1
            try JSONSerialization.data(withJSONObject: style(key)).write(to: url, options: .atomic)
            urls[key] = url
            return url
        } catch {
            assertionFailure("No map style: \(error)")
            return nil
        }
    }

    private static var number = 0

    static func isMountain(_ layer: String) -> Bool { layer.hasPrefix("mountain-") }
    /// What Mountain shows in another way.
    static func isPlain(_ layer: String) -> Bool { layer.hasPrefix("hills") || layer.hasPrefix("name-peak") }
    /// The heights along the lines. The trails lie over them.
    static func isHeight(_ layer: String) -> Bool { layer.hasPrefix("mountain-height") }

    private static func style(_ key: Key) throws -> [String: Any] {
        guard let assets else { throw CocoaError(.fileNoSuchFile) }
        let folder = assets.absoluteString
        let text = try String(
            contentsOf: assets.appending(path: "style-\(key.dark ? "dark" : "light").json"), encoding: .utf8
        ).replacing("{ASSETS}", with: folder.hasSuffix("/") ? String(folder.dropLast()) : folder)
            .replacing("\"{STRONG}\"", with: key.isMetric ? "50" : "100")
            .replacing("\"{METRES}\"", with: key.isMetric ? "1" : "0.3048")
            .replacing("{UNIT}", with: key.isMetric ? "m" : "ft")
        guard var style = try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any],
            let layers = style["layers"] as? [[String: Any]], let sources = style["sources"] as? [String: [String: Any]]
        else { throw CocoaError(.fileReadCorruptFile) }

        // The coarse map of the state has no hills.
        let terrain =
            key.ground.isState ? hills.files(of: key.ground.maps.map(\.terrain)) : key.ground.maps.map(\.terrain)
        let maps: [(basemap: URL, terrain: URL?, contours: URL?, region: Region.ID?)] =
            (key.ground.hasGaps
                ? [key.ground.overview].compactMap(\.self).map { (withSurroundings($0), nil, nil, nil) } : [])
            + zip(key.ground.maps, terrain).map { ($0.basemap, $1, $0.contours, $0.region) }
        let withContours = key.ground.maps.filter { $0.contours != nil }.map(\.region)
        /// The first map has the ids of the style, as nearly always it is the only one.
        func name(_ id: String, _ map: Int) -> String { map == 0 ? id : "\(id)-\(map)" }
        var filled: [String: [String: Any]] = [:]
        for (index, map) in maps.enumerated() {
            for (id, source) in sources {
                guard var url = source["url"] as? String else { continue }
                if url.contains("{TERRAIN}") {
                    guard let terrain = map.terrain else { continue }
                    url = url.replacing("{TERRAIN}", with: terrain.absoluteString)
                }
                if url.contains("{CONTOURS}") {
                    guard let contours = map.contours else { continue }
                    url = url.replacing("{CONTOURS}", with: contours.absoluteString)
                }
                url = url.replacing("{BASEMAP}", with: map.basemap.absoluteString)
                filled[name(id, index)] = source.merging(["url": url]) { $1 }
                // From farther out its tiles reach over the edge of the region, and would lie on its neighbors.
                if key.ground.isState, index > 0, source["maxzoom"] == nil {
                    filled[name(id, index)]?["minzoom"] = near
                }
            }
        }
        style["sources"] = filled
        func filledLayers(_ map: Int) -> [[String: Any]] {
            layers.compactMap { layer in
                let id = layer["id"] as? String ?? ""
                if key.detail.without.contains(where: id.hasPrefix) { return nil }
                // The land is under all of them, once.
                guard let source = layer["source"] as? String else { return map == 0 ? layer : nil }
                guard filled[name(source, map)] != nil else { return nil }
                var filled = layer.merging(["id": name(id, map), "source": name(source, map)]) { $1 }
                if key.isMountain ? isPlain(id) : isMountain(id) {
                    filled["layout"] = (layer["layout"] as? [String: Any] ?? [:]).merging(["visibility": "none"]) { $1 }
                }
                return source == "contours"
                    ? once(filled, others: withContours.filter { $0 != maps[map].region }) : filled
            }
        }
        func isName(_ layer: [String: Any]) -> Bool { layer["type"] as? String == "symbol" }
        // Layer by layer, so that the ground of one map doesn't hide the roads of the other where they overlap.
        func together(_ maps: Range<Int>, _ change: ([[String: Any]]) -> [[String: Any]]) -> [[String: Any]] {
            let all = maps.map { ($0, change(filledLayers($0))) }
            return layers.flatMap { layer -> [[String: Any]] in
                let id = layer["id"] as? String ?? ""
                return all.flatMap { map, layers in layers.filter { $0["id"] as? String == name(id, map) } }
            }
        }
        if key.ground.isState {
            let regions = 1..<maps.count
            let all = filledLayers(0) + regions.flatMap { cover($0, layers, name) } + together(regions, near)
            func isHeight(_ layer: [String: Any]) -> Bool { Self.isHeight(layer["id"] as? String ?? "") }
            style["layers"] =
                all.filter { !isName($0) } + all.filter(isHeight) + all.filter { isName($0) && !isHeight($0) }
        } else {
            style["layers"] = together(maps.indices) { $0 }
        }
        return style
    }

    /// The coarse map with the land and water around the state, so that it doesn't end where the state does. One file, and not
    /// two on the map: MapLibre 7.1 loses the ground of one where both are.
    ///
    /// - Parameter folder: Only tests give one.
    static func withSurroundings(
        _ overview: URL, in folder: URL = .cachesDirectory.appending(path: "Overview", directoryHint: .isDirectory)
    ) -> URL {
        guard let more = assets?.appending(path: "surroundings.pmtiles") else { return overview }
        let disk = FileManager.default
        // Newer surroundings have another size.
        let size = (try? more.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        let copy = folder.appending(path: "\(size)-\(overview.lastPathComponent)")
        if disk.fileExists(atPath: copy.path) { return copy }
        do {
            // Those of older trails.
            try? disk.removeItem(at: folder)
            try disk.createDirectory(at: folder, withIntermediateDirectories: true)
            let new = folder.appending(path: "new")
            try TileArchive.join(overview, with: more, to: new)
            try disk.moveItem(at: new, to: copy)
            return copy
        } catch { return overview }
    }

    /// The coarse map is as good from farther out than this.
    static let near = 9.0

    /// On the map of the state the one of a region only counts close up, so that there is never more to draw than one map.
    private static func near(_ layers: [[String: Any]]) -> [[String: Any]] {
        layers.map { $0.merging(["minzoom": max($0["minzoom"] as? Double ?? 0, near)]) { $1 } }
    }

    /// Without the height lines that another region on this iPhone has too, and is to draw.
    private static func once(_ layer: [String: Any], others: [Region.ID]) -> [String: Any] {
        guard let filter = layer["filter"], !others.isEmpty else { return layer }
        let isNotTheirs: [Any] = others.map { ["!", ["in", "|\($0)|", ["get", "also"]] as [Any]] as [Any] }
        let once: [Any] = ["any", ["!", ["has", "also"]] as [Any], ["all"] as [Any] + isNotTheirs]
        return layer.merging(["filter": ["all", filter, once] as [Any]]) { $1 }
    }

    /// Land in the way of the coarse map under this one, whose roads would lie next to the exact ones.
    private static func cover(
        _ map: Int, _ layers: [[String: Any]], _ name: (String, Int) -> String
    ) -> [[String: Any]] {
        guard let land = layers.first(where: { $0["type"] as? String == "background" }),
            let color = (land["paint"] as? [String: Any])?["background-color"]
        else { return [] }
        return [
            [
                "id": name("cover", map), "type": "fill", "source": name("basemap", map), "source-layer": "earth",
                "minzoom": near, "paint": ["fill-color": color, "fill-antialias": false],
            ]
        ]
    }
}

/// The elevation of several regions, each tile only once: where two meet, both have it, and hills drawn twice would be
/// twice as dark.
@MainActor
final class SharedHills {
    /// Made again when iOS has cleared it away.
    private let folder: URL
    private let read: (URL) throws -> [TileArchive.Tile]

    /// Only tests give anything.
    init(
        in folder: URL = .cachesDirectory.appending(path: "Hills", directoryHint: .isDirectory),
        read: @escaping (URL) throws -> [TileArchive.Tile] = TileArchive.tiles
    ) { (self.folder, self.read) = (folder, read) }

    /// One for each of `files`, in the same order. Each lacks what those before it have. The copies take no room, as the
    /// disk keeps what is in both only once. Those that aren't needed any more go, or a deleted map would still take its.
    func files(of files: [URL]) -> [URL] {
        let disk = FileManager.default
        try? disk.createDirectory(at: folder, withIntermediateDirectories: true)
        // Of the files read so far. Each is read once, and none when all copies are there: this holds up the map.
        var lists: [URL: [TileArchive.Tile]] = [:]
        func list(_ file: URL) throws -> [TileArchive.Tile] {
            if let list = lists[file] { return list }
            let list = try read(file)
            lists[file] = list
            return list
        }
        let all = files.enumerated().map { number, file in
            guard number > 0 else { return file }
            // A file with another content has another name.
            let names = files[...number].map(\.lastPathComponent).joined(separator: " ")
            let hash = SHA256.hash(data: Data(names.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
            let copy = folder.appending(path: "\(hash).pmtiles")
            if disk.fileExists(atPath: copy.path) { return copy }
            let new = folder.appending(path: "\(hash).new")
            do {
                let known = Set(try files[..<number].flatMap(list).map(\.id))
                guard try TileArchive.copy(file, list(file), to: new, without: known) > 0 else { return file }
                try disk.moveItem(at: new, to: copy)
                return copy
            } catch {
                // Too dark along the border is better than no hills.
                try? disk.removeItem(at: new)
                return file
            }
        }
        let used = Set(all.map(\.lastPathComponent))
        for old in (try? disk.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        where !used.contains(old.lastPathComponent) { try? disk.removeItem(at: old) }
        return all
    }
}
