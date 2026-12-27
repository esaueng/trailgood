import Foundation

/// The map style with the places of the unpacked map and the bundled fonts filled in.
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

    private static var urls: [String: URL] = [:]

    static func url(pack: URL, dark: Bool, detail: Detail = .full) throws -> URL {
        let name = "style-\(dark ? "dark" : "light")"
        let file = "\(name)-\(detail.rawValue)"
        if let url = urls[file] { return url }
        guard let assets = Bundle.main.url(forResource: "MapAssets", withExtension: nil) else {
            throw CocoaError(.fileNoSuchFile)
        }
        func text(_ folder: URL) -> String {
            let string = folder.absoluteString
            return string.hasSuffix("/") ? String(string.dropLast()) : string
        }
        let filled = try String(contentsOf: assets.appending(path: "\(name).json"), encoding: .utf8)
            .replacing("{PACK}", with: text(pack)).replacing("{ASSETS}", with: text(assets))
        guard var style = try JSONSerialization.jsonObject(with: Data(filled.utf8)) as? [String: Any],
            let layers = style["layers"] as? [[String: Any]]
        else { throw CocoaError(.fileReadCorruptFile) }
        style["layers"] = layers.filter { layer in
            let id = layer["id"] as? String ?? ""
            return !detail.without.contains { id.hasPrefix($0) }
        }
        // Written once each time the app runs: iOS moves the app's folders on every update.
        if detail == .trail { style["layers"] = (style["layers"] as? [[String: Any]])?.map(withLargerName) }
        let url = URL.temporaryDirectory.appending(path: "\(file).json")
        try JSONSerialization.data(withJSONObject: style).write(to: url, options: .atomic)
        urls[file] = url
        return url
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
