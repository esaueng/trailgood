import Foundation
import TrailKit

/// All trails of the state as a file that MapLibre reads by itself, off the main thread.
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
        let file = folder.appending(path: "trails-\(edition.number)-land.geojson")
        if files.fileExists(atPath: file.path) { return file }
        do {
            try files.createDirectory(at: folder, withIntermediateDirectories: true)
            for old in try files.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) {
                try? files.removeItem(at: old)
            }
            try geoJSON(edition.hikes).write(to: file, options: .atomic)
            return file
        } catch { return nil }
    }

    private static func geoJSON(_ hikes: [Hike]) -> Data {
        var data = Data(#"{"type":"FeatureCollection","features":["#.utf8)
        func add(_ value: Double) {
            let whole = Int((abs(value) * 1e5).rounded())
            if value < 0 { data.append(UInt8(ascii: "-")) }
            data.append(contentsOf: String(whole / 100_000).utf8)
            data.append(UInt8(ascii: "."))
            // The zeros right after the point.
            data.append(contentsOf: String(100_000 + whole % 100_000).utf8.dropFirst())
        }
        for (index, hike) in hikes.enumerated() {
            if index > 0 { data.append(UInt8(ascii: ",")) }
            // Our ids are letters, digits and hyphens. Anything else would have to be escaped.
            let id = hike.id.filter { $0.isLetter || $0.isNumber || "-_.".contains($0) }
            data.append(
                contentsOf:
                    #"{"type":"Feature","properties":{"id":"\#(id)","private":\#(hike.mayBePrivate != nil)},"geometry":{"type":"MultiLineString","coordinates":["#
                    .utf8)
            for (index, line) in hike.lines.enumerated() {
                data.append(contentsOf: (index > 0 ? ",[" : "[").utf8)
                for (index, point) in line.enumerated() {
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
