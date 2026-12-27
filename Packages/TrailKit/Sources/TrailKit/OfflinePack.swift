import CryptoKit
import Foundation

/// An unpacked TrailGood Data region: everything the app needs without a connection.
public struct OfflinePack: Sendable {
    public enum Problem: LocalizedError, Equatable {
        case newerFormat(Int)
        case damaged(String)

        public var errorDescription: String? {
            switch self {
            case .newerFormat: "This map pack needs a newer version of TrailGood."
            case .damaged(let file): "The map pack is damaged (\(file)). Copy it again."
            }
        }
    }

    struct Manifest: Codable {
        struct File: Codable {
            var bytes: Int
            var sha256: String
        }
        var format: Int
        var region: String
        var files: [String: File]
    }

    static let format = 1
    private static let trailFiles = ["hikes.geojson", "closures.geojson"]
    static let required = trailFiles + ["basemap.pmtiles", "terrain.pmtiles"]
    private static let attributionFile = "ATTRIBUTION.txt"

    /// The folder holding `basemap.pmtiles` and `terrain.pmtiles`.
    public let folder: URL
    /// The day the data was built, YYYY-MM-DD.
    public let built: String
    public let attribution: String
    public let hikes: [Hike]

    /// Unpacks `zip` under `root` and opens it. Every file is checked against the manifest before it is
    /// used. A pack that is already unpacked is opened as it is, and older packs are removed.
    public static func install(zip: URL, in root: URL) throws -> OfflinePack {
        let archive = try ZipArchive(url: zip)
        let manifestData = try archive.contents(of: "manifest.json")
        let manifest = try JSONDecoder().decode(Manifest.self, from: manifestData)
        guard manifest.format == format else { throw Problem.newerFormat(manifest.format) }

        let files = FileManager.default
        let name = String(SHA256.hash(data: manifestData).hex.prefix(16))
        let folder = root.appending(path: name, directoryHint: .isDirectory)
        if !isComplete(folder, manifest) {
            let part = root.appending(path: "\(name).part", directoryHint: .isDirectory)
            try? files.removeItem(at: part)
            try? files.removeItem(at: folder)
            try files.createDirectory(at: part, withIntermediateDirectories: true)
            // Only known names are written, so a pack cannot place files anywhere else.
            for file in required {
                guard let want = manifest.files[file] else { throw Problem.damaged(file) }
                let contents = try archive.contents(of: file)
                guard contents.count == want.bytes, SHA256.hash(data: contents).hex == want.sha256 else {
                    throw Problem.damaged(file)
                }
                try contents.write(to: part.appending(path: file))
            }
            try archive.contents(of: attributionFile).write(to: part.appending(path: attributionFile))
            // The rename comes last, so a folder with the final name is always whole.
            try files.moveItem(at: part, to: folder)
        }
        let pack = try OfflinePack(folder: folder)
        for old in (try? files.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        where old.lastPathComponent != name {
            try? files.removeItem(at: old)
        }
        return pack
    }

    /// Opens the trails and closures of a pack without its map, for the watch. They are checked against the manifest of
    /// the whole pack, so they are the same as on the phone.
    public static func openTrails(in folder: URL) throws -> OfflinePack {
        let manifest = try JSONDecoder().decode(
            Manifest.self, from: Data(contentsOf: folder.appending(path: "manifest.json")))
        guard manifest.format == format else { throw Problem.newerFormat(manifest.format) }
        for file in trailFiles {
            let contents = try? Data(contentsOf: folder.appending(path: file))
            guard let contents, SHA256.hash(data: contents).hex == manifest.files[file]?.sha256 else {
                throw Problem.damaged(file)
            }
        }
        return try OfflinePack(folder: folder)
    }

    init(folder: URL) throws {
        let collection = try JSONDecoder().decode(
            HikeCollection.self, from: Data(contentsOf: folder.appending(path: "hikes.geojson")))
        let closures = try JSONDecoder().decode(
            SectionCollection.self, from: Data(contentsOf: folder.appending(path: "closures.geojson")))
        let sections = Dictionary(grouping: closures.features, by: \.properties.hike)
        self.folder = folder
        built = collection.built
        hikes = collection.features.map { feature in
            var hike = feature.hike
            hike.sections = sections[hike.id, default: []].map(\.section)
            return hike
        }
        attribution = try String(contentsOf: folder.appending(path: Self.attributionFile), encoding: .utf8)
    }

    private static func isComplete(_ folder: URL, _ manifest: Manifest) -> Bool {
        required.allSatisfy { name in
            let size = try? folder.appending(path: name).resourceValues(forKeys: [.fileSizeKey]).fileSize
            return size != nil && size == manifest.files[name]?.bytes
        }
    }
}

extension Sequence<UInt8> {
    var hex: String { map { String(format: "%02x", $0) }.joined() }
}
