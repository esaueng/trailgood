import Foundation
import WaterKit

/// A hike being recorded, or one already saved: a folder with `hike.json` and the GPS fixes in MadeGood's
/// raw format, which keeps everything already written readable if the app or phone dies.
public struct HikeRecording: Sendable, Hashable, Identifiable, Codable {
    public var id: UUID
    public var hikeID: String
    public var hikeName: String
    public var startedAt: Double
    /// Nil until the hike is ended. One found without it on launch was cut short, or forgotten.
    public var endedAt: Double?
    /// Distance hiked, m, saved at the end.
    public var distance: Double?
    /// The breaks in which nothing counted, in order. Only the last can still be going on. Nil in hikes from before
    /// there were any.
    public private(set) var pauses: [Pause]?
    /// The route it follows, as it was at the start. Nil in hikes without one and from before there were any.
    public private(set) var route: Route?
    /// The workout in Apple Health that this hike is saved as. Nil when it isn't there.
    public var healthWorkout: UUID?

    public struct Pause: Sendable, Hashable, Codable {
        public var from: Double
        public var to: Double?
    }

    public init(id: UUID = UUID(), hike: Hike, startedAt: Double) {
        self.id = id
        hikeID = hike.id
        hikeName = hike.name
        route = hike.route
        self.startedAt = startedAt
    }

    public var isPaused: Bool { pauses?.last.map { $0.to == nil } ?? false }

    public mutating func pause(at now: Double) {
        if !isPaused { pauses = (pauses ?? []) + [Pause(from: now)] }
    }

    public mutating func goOn(at now: Double) {
        guard isPaused, let last = pauses?.indices.last else { return }
        pauses?[last].to = now
    }

    /// Whether a fix that arrives now is part of the hike. After a break Core Location can still send one from before
    /// it. The tracker has gone on without that, so it must not be saved either: replayed, it would count.
    public func takes(_ fix: GPSFix) -> Bool { !isPaused && fix.t >= pauses?.last?.to ?? startedAt }

    /// How long the hiker has been hiking at `now` or at the end, s, without the breaks.
    public func duration(at now: Double) -> Double {
        let end = endedAt ?? now
        let breaks = (pauses ?? []).reduce(0) { $0 + max(0, min($1.to ?? end, end) - min($1.from, end)) }
        return max(0, end - startedAt - breaks)
    }
}

public struct HikeStore: Sendable {
    private static let infoFile = "hike.json"
    /// The hikes that came from another device.
    private static let receivedFile = "received.json"
    /// A hike cut off no longer ago than this, s, goes on by itself. After longer it may have been forgotten.
    private static let goesOnFor = 3600.0
    public let root: URL

    public init(root: URL) { self.root = root }

    public func folder(of recording: HikeRecording) -> URL {
        root.appending(path: recording.id.uuidString, directoryHint: .isDirectory)
    }

    public func save(_ recording: HikeRecording) throws {
        let folder = folder(of: recording)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSONEncoder().encode(recording).write(to: folder.appending(path: Self.infoFile), options: .atomic)
    }

    /// Newest first. Folders that cannot be read are left alone and out of the list.
    public func all() -> [HikeRecording] {
        let folders = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        return folders.compactMap { folder in
            guard let data = try? Data(contentsOf: folder.appending(path: Self.infoFile)) else { return nil }
            return try? JSONDecoder().decode(HikeRecording.self, from: data)
        }.sorted { $0.startedAt > $1.startedAt }
    }

    public func delete(_ recording: HikeRecording) throws {
        try FileManager.default.removeItem(at: folder(of: recording))
    }

    /// Appends fixes to `recording`. One cut off mid-write is repaired first, so nothing after it is lost.
    public func writer(for recording: HikeRecording) throws -> RawStreamWriter {
        try repair(recording)
        return RawStreamWriter(stream: .gps, folder: folder(of: recording))
    }

    private func repair(_ recording: HikeRecording) throws {
        try RawStreamRepair.repair(gpsFile(of: recording))
    }

    private func gpsFile(of recording: HikeRecording) -> URL {
        folder(of: recording).appending(path: RawFormat.Stream.gps.gzippedFileName)
    }

    /// All there is of a finished hike, to hand to another device.
    public func parcel(of recording: HikeRecording) throws -> HikeParcel {
        try repair(recording)
        let url = gpsFile(of: recording)
        let hasFixes = FileManager.default.fileExists(atPath: url.path)
        return HikeParcel(recording: recording, gps: hasFixes ? try Data(contentsOf: url) : Data())
    }

    /// Saves a hike from another device. One that came before stays as it is here, also when it was deleted since: the
    /// other device sends it again until it knows that it has arrived.
    public func receive(_ parcel: HikeParcel) throws {
        let recording = parcel.recording
        var received = received()
        if received.contains(recording.id) { return }
        let folder = folder(of: recording)
        if !FileManager.default.fileExists(atPath: folder.appending(path: Self.infoFile).path) {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try parcel.gps.write(to: gpsFile(of: recording), options: .atomic)
            // Last, as only this puts it on the list.
            try save(recording)
        }
        received.append(recording.id)
        try JSONEncoder().encode(received).write(to: root.appending(path: Self.receivedFile), options: .atomic)
    }

    private func received() -> [UUID] {
        guard let data = try? Data(contentsOf: root.appending(path: Self.receivedFile)) else { return [] }
        return (try? JSONDecoder().decode([UUID].self, from: data)) ?? []
    }

    /// Whether an unfinished hike was still being recorded shortly before `now`.
    public func isRecent(_ recording: HikeRecording, at now: Double) throws -> Bool {
        try repair(recording)
        return now - lastTime(of: recording, try fixes(of: recording)) <= Self.goesOnFor
    }

    private func lastTime(of recording: HikeRecording, _ fixes: [GPSFix]) -> Double {
        fixes.reduce(recording.startedAt) { max($0, $1.t) }
    }

    /// Ends a recording that does not go on, at its last fix or before the drive home, so it is listed and can
    /// be shared.
    public func close(_ recording: HikeRecording) throws {
        try repair(recording)
        let fixes = try fixes(of: recording)
        // Distance does not depend on the trail.
        let tracker = replay(fixes, of: recording)
        var closed = recording
        // The last one saved, even if too rough to count.
        let end = tracker.end(at: lastTime(of: recording, fixes))
        closed.endedAt = end.at
        closed.distance = end.distance
        try save(closed)
    }

    /// The fixes to share: from the start of the hike to its end, without those too rough to show the way.
    public func track(of recording: HikeRecording) throws -> [GPSFix] {
        let times = recording.startedAt...max(recording.startedAt, recording.endedAt ?? .infinity)
        let accuracy = HikeTracker.Config().maximumAccuracy
        return try fixes(of: recording).filter {
            times.contains($0.t) && $0.horizontalAccuracy ?? .infinity <= accuracy
        }
    }

    /// Where the hiker walked, for a map: the same line as during the hike, so without a drive in between.
    public func lines(of recording: HikeRecording) throws -> [[Coordinate]] {
        // The path does not depend on the trail.
        replay(try track(of: recording), of: recording).path.filter { $0.count >= 2 }
    }

    /// The tracker as it was after the last saved fix and break.
    public func tracker(
        of recording: HikeRecording, on graph: TrailGraph, along course: RouteCourse? = nil
    ) throws -> HikeTracker {
        replay(try fixes(of: recording), of: recording, on: graph, along: course)
    }

    private func replay(
        _ fixes: [GPSFix], of recording: HikeRecording, on graph: TrailGraph = TrailGraph(lines: []),
        along course: RouteCourse? = nil
    ) -> HikeTracker {
        var tracker = HikeTracker(graph: graph, startedAt: recording.startedAt, course: course)
        var pauses = (recording.pauses ?? [])[...]
        /// The breaks up to `time`, in the order in which they came.
        func takeBreaks(until time: Double) {
            while let pause = pauses.first, pause.from < time {
                tracker.pause(at: pause.from)
                guard let to = pause.to, to <= time else { return }
                tracker.goOn(at: to)
                pauses.removeFirst()
            }
        }
        for fix in fixes {
            takeBreaks(until: fix.t)
            tracker.ingest(fix)
        }
        takeBreaks(until: .infinity)
        return tracker
    }

    /// Every fix that was saved, in the order it was recorded, with `t` in Unix seconds.
    public func fixes(of recording: HikeRecording) throws -> [GPSFix] {
        let url = gpsFile(of: recording)
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        let data = try Data(contentsOf: url)
        // Empty when the app was killed before its first write finished.
        guard !data.isEmpty else { return [] }
        let text = try Gzip.decompressAvailable(data).data
        let decoder = JSONDecoder()
        return text.split(separator: 0x0A).compactMap { line in
            (try? decoder.decode(RawFormat.GPSLine.self, from: Data(line)))?.fix
        }
    }
}

extension RawFormat.GPSLine {
    public var fix: GPSFix {
        GPSFix(
            t: ts, latitude: lat, longitude: lon, altitude: alt, horizontalAccuracy: hacc, verticalAccuracy: vacc,
            speed: spd, speedAccuracy: spdacc, course: crs, courseAccuracy: crsacc)
    }
}

/// GPX 1.1, for other apps. WaterKit's writer names a water sport, so hikes have their own.
public enum HikeGPX {
    /// A gap longer than this starts a new segment, s, as in MadeGood.
    fileprivate static let segmentGap = GPXWriter.defaultSegmentGap

    public static func string(name: String, fixes: [GPSFix]) -> String {
        var xml = """
            <?xml version="1.0" encoding="UTF-8"?>
            <gpx version="1.1" creator="TrailGood" xmlns="http://www.topografix.com/GPX/1/1">
              <trk>
                <name>\(escape(name))</name>
                <type>hiking</type>
                <trkseg>

            """
        var last: Double?
        for fix in fixes {
            if let last, fix.t - last > segmentGap { xml += "    </trkseg>\n    <trkseg>\n" }
            last = fix.t
            let time = Date(timeIntervalSince1970: fix.t).formatted(.iso8601)
            let height = fix.altitude.map { "<ele>\($0)</ele>" } ?? ""
            xml +=
                "      <trkpt lat=\"\(fix.latitude)\" lon=\"\(fix.longitude)\">\(height)<time>\(time)</time></trkpt>\n"
        }
        return xml + "    </trkseg>\n  </trk>\n</gpx>\n"
    }

    static func escape(_ text: String) -> String {
        text.replacing("&", with: "&amp;").replacing("<", with: "&lt;").replacing(">", with: "&gt;")
    }
}
