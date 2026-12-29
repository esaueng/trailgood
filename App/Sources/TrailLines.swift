import Foundation
import TrailKit

/// The outlines of all trails of the state as a file that MapLibre reads by itself, off the main thread. For a map from
/// farther out: from close up it gets their exact lines from `TrailTiles`.
enum TrailLines {
    private static let folder = URL.cachesDirectory.appending(path: "Trails", directoryHint: .isDirectory)

    /// Made once for each edition. Nil when the phone is full: then the map has only the dots.
    @concurrent
    static func file(for edition: Edition) async -> URL? {
        #if DEBUG
            // For a UI test in which the map gets another look meanwhile.
            let pause = UserDefaults.standard.double(forKey: "trailLinesPause")
            if pause > 0 { try? await Task.sleep(for: .seconds(pause)) }
        #endif
        let files = FileManager.default
        let file = folder.appending(path: "trails-\(edition.number)-once.geojson")
        if files.fileExists(atPath: file.path) { return file }
        do {
            try files.createDirectory(at: folder, withIntermediateDirectories: true)
            for old in try files.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) {
                try? files.removeItem(at: old)
            }
            try geoJSON(edition.outlinesOnce()).write(to: file, options: .atomic)
            return file
        } catch { return nil }
    }

    private static func geoJSON(_ lines: [TrailLine]) -> Data {
        var data = Data(#"{"type":"FeatureCollection","features":["#.utf8)
        func add(_ value: Double) {
            let whole = Int((abs(value) * 1e5).rounded())
            if value < 0 { data.append(UInt8(ascii: "-")) }
            data.append(contentsOf: String(whole / 100_000).utf8)
            data.append(UInt8(ascii: "."))
            // The zeros right after the point.
            data.append(contentsOf: String(100_000 + whole % 100_000).utf8.dropFirst())
        }
        for (index, line) in lines.enumerated() {
            if index > 0 { data.append(UInt8(ascii: ",")) }
            // Our ids are letters, digits and hyphens. Anything else would have to be escaped.
            let ids = line.trails.map { $0.filter { $0.isLetter || $0.isNumber || "-_.".contains($0) } }
            data.append(
                contentsOf:
                    #"{"type":"Feature","properties":{"id":"\#(ids.first ?? "")","ids":"\#(TrailLine.mark(ids))","private":\#(line.mayBePrivate)},"geometry":{"type":"LineString","coordinates":["#
                    .utf8)
            for (index, point) in line.points.enumerated() {
                data.append(contentsOf: (index > 0 ? ",[" : "[").utf8)
                add(point.longitude)
                data.append(UInt8(ascii: ","))
                add(point.latitude)
                data.append(UInt8(ascii: "]"))
            }
            data.append(contentsOf: "]}}".utf8)
        }
        data.append(contentsOf: "]}".utf8)
        return data
    }
}
