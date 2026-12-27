import Foundation

/// The map style with the places of the unpacked map and the bundled fonts filled in.
enum MapStyle {
    static func url(pack: URL, dark: Bool) throws -> URL {
        let name = dark ? "style-dark" : "style-light"
        guard let assets = Bundle.main.url(forResource: "MapAssets", withExtension: nil) else {
            throw CocoaError(.fileNoSuchFile)
        }
        func text(_ folder: URL) -> String {
            let string = folder.absoluteString
            return string.hasSuffix("/") ? String(string.dropLast()) : string
        }
        let style = try String(contentsOf: assets.appending(path: "\(name).json"), encoding: .utf8)
            .replacing("{PACK}", with: text(pack)).replacing("{ASSETS}", with: text(assets))
        // Written each time: iOS moves the app's folders on every update.
        let url = URL.temporaryDirectory.appending(path: "\(name).json")
        try style.write(to: url, atomically: true, encoding: .utf8)
        return url
    }
}
