#if DEBUG
    import Foundation
    import TrailKit
    import WaterKit

    /// The trails and maps that a UI test brings along, so that it never needs a connection. Not in the app that people get.
    struct TestLibrary {
        /// Where new files come from. The one named `offline` or `cellular` says what connection there is.
        let folder: URL
        let library: Library
        /// The regions whose maps are on this iPhone from the start.
        private let maps: [Region.ID]
        /// They came with their height lines, and not before there were any.
        private let haveLines: Bool
        /// A route that was opened from another app.
        let route: URL?
        /// Empty unless the test brings some along.
        let weather: WeatherLibrary

        /// Nil when the app wasn't started by a test.
        init?() {
            let given = ProcessInfo.processInfo.environment
            guard let folder = given["TRAILS_FROM"], let root = given["TRAILS_ROOT"],
                let key = given["TRAILS_KEY"].flatMap({ SigningKey(id: "test", base64: $0) })
            else { return nil }
            self.folder = URL(filePath: folder, directoryHint: .isDirectory)
            maps = given["TRAILS_MAPS"]?.split(separator: " ").map(String.init) ?? []
            haveLines = given["TRAILS_MAPS_WITHOUT_LINES"] == nil
            route = given["TRAILS_ROUTE"].map { URL(filePath: $0) }
            let ownRoot = URL(filePath: root, directoryHint: .isDirectory).deletingLastPathComponent()
            weather = WeatherLibrary.forTests(
                root: ownRoot.appending(path: "WeatherOnPhone", directoryHint: .isDirectory),
                from: given["WEATHER_FROM"].map { URL(filePath: $0, directoryHint: .isDirectory) }
                    ?? ownRoot.appending(path: "NoWeather", directoryHint: .isDirectory), key: key)
            library = Library.forTests(
                root: URL(filePath: root, directoryHint: .isDirectory),
                bundle: URL(filePath: given["TRAILS_IN_APP"] ?? folder, directoryHint: .isDirectory), from: self.folder,
                key: key, pause: .milliseconds(given["TRAILS_PAUSE"].flatMap(Int.init) ?? 0),
                rule: { Maps.cellularRule })
        }

        /// The hikes of the test alone, and not those that are in the simulator.
        static var hikes: URL? {
            ProcessInfo.processInfo.environment["HIKES_ROOT"].map { URL(filePath: $0, directoryHint: .isDirectory) }
        }

        /// The same for the hiker's own routes.
        static var routes: URL? {
            ProcessInfo.processInfo.environment["ROUTES_ROOT"].map { URL(filePath: $0, directoryHint: .isDirectory) }
        }

        /// What "Add photos" adds at once, in the order of their names, as a test can't rely on the photos of the simulator. Nil for
        /// the system's picker.
        static var photos: [any PhotoSource]? {
            guard let folder = ProcessInfo.processInfo.environment["PHOTOS_FROM"] else { return nil }
            let files = try? FileManager.default.contentsOfDirectory(
                at: URL(filePath: folder, directoryHint: .isDirectory), includingPropertiesForKeys: nil)
            return (files ?? []).sorted { $0.lastPathComponent < $1.lastPathComponent }.map(Photo.init)
        }

        private struct Photo: PhotoSource {
            let original: URL

            func file() async throws -> URL {
                // As if it were only in iCloud, or came slowly from there.
                let name = original.lastPathComponent
                if name.contains("cloud") { throw URLError(.notConnectedToInternet) }
                if name.contains("slow") { try await Task.sleep(for: .seconds(4)) }
                let copy = try HikePhotos.newFile(original.pathExtension)
                try FileManager.default.copyItem(at: original, to: copy)
                return copy
            }
        }

        /// A hike that was finished two days ago, as no test can walk for hours. The first time only.
        ///
        /// - Returns: Whether there is a new one.
        func putHike(on edition: Edition, in store: HikeStore) -> Bool {
            let given = ProcessInfo.processInfo.environment
            guard let root = Self.hikes, !FileManager.default.fileExists(atPath: root.path),
                let hike = edition.hikes.first(where: { $0.id == given["HIKED_ON"] }),
                let places = given["HIKED_ALONG"]?.split(separator: " ")
                    .map({ $0.split(separator: ",").compactMap { Double($0) } })
            else { return false }
            let line = places.map { Coordinate(latitude: $0[0], longitude: $0[1]) }
            var time = Date.now.timeIntervalSince1970 - 2 * 86_400
            let recording = HikeRecording(hike: hike, startedAt: time)
            do {
                try store.save(recording)
                let writer = try store.writer(for: recording)
                for (from, to) in zip(line, line.dropFirst()) {
                    // A fix every two seconds, at the pace of a walk.
                    let steps = max(Int(from.distance(to: to) / 2.6), 1)
                    for step in 1...steps {
                        let share = Double(step) / Double(steps)
                        time += 2
                        writer.append(
                            RawFormat.GPSLine(
                                ts: time, lat: from.latitude + (to.latitude - from.latitude) * share,
                                lon: from.longitude + (to.longitude - from.longitude) * share, alt: 200, hacc: 5,
                                spd: 1.3))
                    }
                }
                guard writer.flushAndWait() else { return false }
                try store.close(recording)
                return true
            } catch {
                return false
            }
        }

        /// A longer recording of the last hike comes, as from the watch: back again on the same way. It comes once the test has made
        /// the file that it names.
        static func walkBack(in store: HikeStore) async -> Bool {
            guard let sign = ProcessInfo.processInfo.environment["WALKS_BACK_ON"] else { return false }
            while !FileManager.default.fileExists(atPath: sign) { try? await Task.sleep(for: .milliseconds(300)) }
            return await Task.detached {
                guard let recording = store.all().first, let old = try? store.copy(of: recording),
                    let last = old.lines.last
                else { return false }
                let back = old.lines.dropLast().reversed().map { line in
                    var line = line
                    line.ts = last.ts + (last.ts - line.ts)
                    return line
                }
                var copy = HikeCopy(recording, lines: old.lines + back)
                let end = store.tracker(of: copy, on: TrailGraph(lines: [])).end(at: copy.lines.last?.ts ?? last.ts)
                copy.recording.end(end, fixes: copy.lines.count)
                return (try? store.take(copy)) != nil
            }.value
        }

        func putMaps() async {
            for map in maps { try? await library.putMap(of: map, from: folder, hasContours: haveLines) }
        }
    }
#endif
