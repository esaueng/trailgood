import Foundation
import TrailKit

/// The outlines of all trails of the state as a file that MapLibre reads by itself, off the main thread. For a map from
/// farther out: from close up it gets their exact lines from `TrailTiles`.
enum TrailLines {
    private static let folder = URL.cachesDirectory.appending(path: "Trails", directoryHint: .isDirectory)

    /// Made once for each edition, and once more for each choice of trails. Nil when the phone is full: then the map only has
    /// lines from close up.
    ///
    /// - Parameter only: The trails that are on the map, or nil for all.
    @concurrent
    static func file(for edition: Edition, only: Set<Hike.ID>?) async -> URL? {
        #if DEBUG
            // For a UI test in which the map gets another look meanwhile.
            let pause = UserDefaults.standard.double(forKey: "trailLinesPause")
            if pause > 0 { try? await Task.sleep(for: .seconds(pause)) }
        #endif
        let files = FileManager.default
        let all = "trails-\(edition.number)-lines"
        // A choice is only for as long as the app runs.
        let file = folder.appending(path: only.map { "\(all)-\($0.hashValue).geojson" } ?? "\(all).geojson")
        if files.fileExists(atPath: file.path) { return file }
        do {
            try files.createDirectory(at: folder, withIntermediateDirectories: true)
            for old in try files.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            where old.lastPathComponent != "\(all).geojson" {
                try? files.removeItem(at: old)
            }
            try geoJSON(edition.outlinesOnce(of: only)).write(to: file, options: .atomic)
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
        for (index, lines) in TrailLine.alike(lines).enumerated() {
            if index > 0 { data.append(UInt8(ascii: ",")) }
            let line = lines[0]
            // Our ids are letters, digits and hyphens. Anything else would have to be escaped.
            let ids = line.trails.map { $0.filter { $0.isLetter || $0.isNumber || "-_.".contains($0) } }
            data.append(
                contentsOf:
                    #"{"type":"Feature","properties":{"ids":"\#(TrailLine.mark(ids))","private":\#(line.mayBePrivate),"closed":\#(line.isClosed),"short":\#(line.isShort)},"geometry":{"type":"MultiLineString","coordinates":["#
                    .utf8)
            for (index, line) in lines.enumerated() {
                data.append(contentsOf: (index > 0 ? ",[" : "[").utf8)
                for (index, point) in line.points.enumerated() {
                    data.append(contentsOf: (index > 0 ? ",[" : "[").utf8)
                    add(point.longitude)
                    data.append(UInt8(ascii: ","))
                    add(point.latitude)
                    data.append(UInt8(ascii: "]"))
                }
                data.append(UInt8(ascii: "]"))
            }
            data.append(contentsOf: "]}}".utf8)
        }
        data.append(contentsOf: "]}".utf8)
        return data
    }
}
