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
            }
        }
        style["sources"] = filled
        // Layer by layer, so that the ground of one map doesn't hide the roads of the other where they overlap.
        style["layers"] = layers.flatMap { layer -> [[String: Any]] in
            let id = layer["id"] as? String ?? ""
            if key.detail.without.contains(where: id.hasPrefix) { return [] }
            let layer = key.detail == .trail ? withLargerName(layer) : layer
            guard let source = layer["source"] as? String else { return [layer] }
            return maps.indices.filter { filled[name(source, $0)] != nil }.map {
                layer.merging(["id": name(id, $0), "source": name(source, $0)]) { $1 }
            }
        }
        return style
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
