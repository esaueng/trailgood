import Foundation
import Synchronization
import TrailKit

/// The outlines of all trails of the state as a file that MapLibre reads by itself, off the main thread. For a map from
/// farther out: from close up it gets their exact lines from `TrailTiles`.
///
/// While somebody types a search, one file is asked for after the other. Only the last one that was asked for may take files
/// away, and never one that MapLibre may still have to read: nothing would make it again.
final class TrailLines: Sendable {
    static let shared = TrailLines(
        in: URL.cachesDirectory.appending(path: "Trails", directoryHint: .isDirectory))

    private let folder: URL
    private let state = Mutex<(turn: Int, used: URL?)>((0, nil))

    init(in folder: URL) { self.folder = folder }

    /// Whoever wants a file takes a number, in the order in which they want them.
    func next() -> Int {
        state.withLock { state in
            state.turn += 1
            return state.turn
        }
    }

    /// MapLibre gets this one now, and may read it at any time from here on.
    func use(_ file: URL) { state.withLock { $0.used = file } }

    /// Made once for each edition, and once more for each choice of trails. Nil when the phone is full: then the map only has
    /// lines from close up. Nil also when another one was asked for since.
    ///
    /// - Parameter only: The trails that are on the map, or nil for all.
    @concurrent
    func file(for edition: Edition, only: Set<Hike.ID>?, turn: Int) async -> URL? {
        #if DEBUG
            // For a UI test in which the map gets another look meanwhile.
            let pause = UserDefaults.standard.double(forKey: "trailLinesPause")
            if pause > 0 { try? await Task.sleep(for: .seconds(pause)) }
        #endif
        // Another name than before, as what is in it has changed.
        let all = "trails-\(edition.number)-closures"
        // A choice is only for as long as the app runs.
        return file(only.map { "\(all)-\($0.hashValue).geojson" }, all: "\(all).geojson", turn: turn) {
            edition.outlinesOnce(of: only)
        }
    }

    /// - Parameters:
    ///   - choice: The name of a file with only some trails, or nil for the one with all.
    ///   - all: The name of that one. It is kept, as it is wanted again and again.
    func file(_ choice: String?, all: String, turn: Int, lines: () -> [TrailLine]) -> URL? {
        let file = folder.appending(path: choice ?? all)
        guard isLast(turn) else { return nil }
        if FileManager.default.fileExists(atPath: file.path) { return file }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            for old in try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            where old.lastPathComponent != all {
                remove(old, turn: turn)
            }
            let data = Self.geoJSON(lines())
            guard isLast(turn) else { return nil }
            try data.write(to: file, options: .atomic)
            return file
        } catch { return nil }
    }

    private func isLast(_ turn: Int) -> Bool { state.withLock { $0.turn == turn } }

    /// Looks again for each file, as another one can be asked for at any time.
    private func remove(_ file: URL, turn: Int) {
        state.withLock { state in
            guard state.turn == turn, state.used?.lastPathComponent != file.lastPathComponent else { return }
            try? FileManager.default.removeItem(at: file)
        }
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
                    #"{"type":"Feature","properties":{"ids":"\#(TrailLine.mark(ids))","private":\#(line.mayBePrivate),"closure":\#(line.closure.rawValue),"short":\#(line.isShort)},"geometry":{"type":"MultiLineString","coordinates":["#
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
