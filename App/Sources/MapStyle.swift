import Foundation

/// The map style with the places of the maps on this iPhone and the bundled fonts filled in.
@MainActor
enum MapStyle {
    /// How much a map shows. The small ones in lists only have the ground, and under 90 points no roads either. On the
    /// trail the names are larger.
    enum Detail: String {
        case full, trail, small, tiny

        /// Starts of the ids of the layers left out, which `scripts/make-style.mjs` gives them.
        var without: [String] {
            switch self {
            case .full, .trail: []
            case .small: ["name-", "hills", "way-"]
            case .tiny: ["name-", "hills", "way-", "road"]
            }
        }
    }

    private struct Key: Hashable {
        var ground: Ground
        var dark: Bool
        var detail: Detail
    }

    private static var urls: [Key: URL] = [:]

    /// Nil only when the app is damaged.
    static func url(of ground: Ground, dark: Bool, detail: Detail = .full) -> URL? {
        let key = Key(ground: ground, dark: dark, detail: detail)
        if let url = urls[key] { return url }
        do {
            // Written once each time the app runs: iOS moves the app's folders on every update.
            let url = URL.temporaryDirectory.appending(path: "style-\(urls.count).json")
            try JSONSerialization.data(withJSONObject: style(key)).write(to: url, options: .atomic)
            urls[key] = url
            return url
        } catch {
            assertionFailure("No map style: \(error)")
            return nil
        }
    }

    private static func style(_ key: Key) throws -> [String: Any] {
        guard let assets = Bundle.main.url(forResource: "MapAssets", withExtension: nil) else {
            throw CocoaError(.fileNoSuchFile)
        }
        let folder = assets.absoluteString
        let text = try String(
            contentsOf: assets.appending(path: "style-\(key.dark ? "dark" : "light").json"), encoding: .utf8
        ).replacing("{ASSETS}", with: folder.hasSuffix("/") ? String(folder.dropLast()) : folder)
        guard var style = try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any],
            let layers = style["layers"] as? [[String: Any]], let sources = style["sources"] as? [String: [String: Any]]
        else { throw CocoaError(.fileReadCorruptFile) }

        // The coarse map of the state has no hills.
        let maps: [(basemap: URL, terrain: URL?)] =
            (key.ground.hasGaps ? [key.ground.overview].compactMap(\.self).map { ($0, nil) } : [])
            + key.ground.maps.map { ($0.basemap, $0.terrain) }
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
                url = url.replacing("{BASEMAP}", with: map.basemap.absoluteString)
                filled[name(id, index)] = source.merging(["url": url]) { $1 }
                // From farther out its tiles reach over the edge of the region, and would lie on its neighbors.
                if key.ground.isState, index > 0, source["maxzoom"] == nil { filled[name(id, index)]?["minzoom"] = near }
            }
        }
        style["sources"] = filled
        func filledLayers(_ map: Int) -> [[String: Any]] {
            layers.compactMap { layer in
                let id = layer["id"] as? String ?? ""
                if key.detail.without.contains(where: id.hasPrefix) { return nil }
                let layer = key.detail == .trail ? withLargerName(layer) : layer
                // The land is under all of them, once.
                guard let source = layer["source"] as? String else { return map == 0 ? layer : nil }
                guard filled[name(source, map)] != nil else { return nil }
                return layer.merging(["id": name(id, map), "source": name(source, map)]) { $1 }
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
            style["layers"] = all.filter { !isName($0) } + all.filter(isName)
        } else {
            style["layers"] = together(maps.indices) { $0 }
        }
        return style
    }

    /// The coarse map is as good from farther out than this.
    private static let near = 9.0

    /// On the map of the state the one of a region only counts close up, so that there is never more to draw than one map.
    private static func near(_ layers: [[String: Any]]) -> [[String: Any]] {
        layers.map { $0.merging(["minzoom": max($0["minzoom"] as? Double ?? 0, near)]) { $1 } }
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

    /// At least 14 points, to be read while walking.
    private static func withLargerName(_ layer: [String: Any]) -> [String: Any] {
        guard var layout = layer["layout"] as? [String: Any], let size = layout["text-size"] as? Double else {
            return layer
        }
        layout["text-size"] = max(size, 14)
        return layer.merging(["layout": layout]) { $1 }
    }
}
