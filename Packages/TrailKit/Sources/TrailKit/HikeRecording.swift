import Foundation
import Synchronization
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
    /// How long the hiker was on the move, s, saved at the end. Nil in hikes from before that was measured.
    public var movingTime: Double?
    /// How fast the hiker usually was when it began, for how long the rest takes. Only while the hike goes on: a finished
    /// one says nothing about what the app has learned. Nil in hikes from before there was any.
    public private(set) var pace: PersonalPace?
    /// The breaks in which nothing counted, in order. Only the last can still be going on. Nil in hikes from before
    /// there were any.
    public private(set) var pauses: [Pause]?
    /// The route it follows, as it was at the start. Nil in hikes without one and from before there were any.
    public private(set) var route: Route?
    /// The number of the edition whose trails it began on. Nil in hikes from before there were any.
    public private(set) var edition: Int?
    /// The workout in Apple Health that this hike is saved as. Nil when it isn't there.
    public var healthWorkout: UUID?
    /// Whether the watch saved that workout. The iPhone may not be able to remove it then: Apple only says that an app can
    /// delete what it saved itself, and not whether that goes for its watch app too.
    public private(set) var isWorkoutOfWatch: Bool?

    /// Who has recorded which part. Nil in hikes from before the watch and the iPhone could share one.
    public private(set) var stretches: [Stretch]?
    /// How many fixes it has, noted when it ended. Nil before that, and in hikes from before this was noted.
    public private(set) var fixes: Int?
    /// The watch has a workout of this hike and will say which. Until then, Unix seconds, the iPhone saves none itself.
    public var workoutComesUntil: Double?

    /// Only on the watch, or for what came from there.
    mutating func take(workoutOfWatch workout: UUID) {
        (healthWorkout, isWorkoutOfWatch, workoutComesUntil) = (workout, true, nil)
    }

    /// Who records it. Nil in a hike from before there were stretches.
    public var writer: HikeSide? { stretches?.last?.by }

    mutating func beginStretch(by side: HikeSide, after fixes: Int) {
        let from = HikePosition(fixes: fixes, breaks: HikeOutline.breaks(in: pauses ?? []))
        // What was recorded before there were any is the same wherever it is.
        let before = stretches ?? (fixes > 0 ? [Stretch(id: id, by: side, from: .init(fixes: 0, breaks: 0))] : [])
        stretches = before + [Stretch(id: UUID(), by: side, from: from)]
    }

    /// - Parameter fixes: How many there are, when they are known better than by what was noted.
    public func outline(fixes: Int? = nil) -> HikeOutline {
        HikeOutline(
            id: id, startedAt: startedAt,
            stretches: stretches ?? [Stretch(id: id, by: .watch, from: .init(fixes: 0, breaks: 0))],
            fixes: fixes ?? self.fixes ?? 0, pauses: pauses ?? [],
            over: endedAt.map { Over(at: $0, distance: distance ?? 0, movingTime: movingTime) })
    }

    /// Takes over what the other device says of the hike.
    /// - Parameter time: Only the breaks up to then, and no end, as the fixes after it aren't here yet. Nil when all are.
    mutating func take(_ outline: HikeOutline, until time: Double? = nil) {
        stretches = outline.stretches
        var breaks = outline.pauses
        if let time {
            breaks = breaks.filter { $0.from <= time }
            if let last = breaks.indices.last, let to = breaks[last].to, to > time { breaks[last].to = nil }
        }
        pauses = breaks.isEmpty ? nil : breaks
        let over = time == nil ? outline.over : nil
        (endedAt, distance, movingTime) = (over?.at, over?.distance, over?.movingTime)
        fixes = over == nil ? nil : outline.fixes
        if over != nil { pace = nil }
    }

    /// Only while it is handed from one device to the other.
    mutating func take(route: Route?) { self.route = route }

    /// A part of the hike as one of its own, only to measure how far the hiker went in it.
    static func part(from time: Double, pauses: [Pause]) -> HikeRecording {
        var part = HikeRecording(hike: .withoutTrail(named: ""), startedAt: time)
        part.pauses = pauses.filter { $0.to ?? .infinity > time }
        return part
    }

    public struct Pause: Sendable, Hashable, Codable {
        public var from: Double
        public var to: Double?
    }

    public init(
        id: UUID = UUID(), hike: Hike, startedAt: Double, edition: Int? = nil, pace: PersonalPace? = nil
    ) {
        self.id = id
        hikeID = hike.id
        hikeName = hike.name
        route = hike.route
        self.startedAt = startedAt
        (self.edition, self.pace) = (edition, pace)
    }

    /// - Parameter fixes: How many it has.
    public mutating func end(_ end: HikeTracker.End, fixes: Int? = nil) {
        (endedAt, distance, movingTime, pace) = (end.at, end.distance, end.movingTime, nil)
        self.fixes = fixes
    }

    /// Whether it began on the trails of `edition`. On others it can't go on: a trail with the same name can be somewhere
    /// else there, and then the way and the warnings would be wrong. One without a trail can go on with any.
    public func began(on edition: Edition) -> Bool { hasNoTrail || self.edition == edition.number }

    /// The hiker went wherever they liked, without a trail or a route.
    public var hasNoTrail: Bool { hikeID == Hike.ownWay }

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

    /// Too little to be worth keeping, most likely started by accident: m and s.
    public static func isTiny(distance: Double, duration: Double) -> Bool { distance < 100 && duration < 600 }
}

public struct HikeStore: Sendable {
    private static let infoFile = "hike.json"
    /// The hikes that came from another device.
    private static let receivedFile = "received.json"
    /// A hike cut off no longer ago than this, s, goes on by itself. After longer it may have been forgotten.
    private static let goesOnFor = 3600.0
    /// Reading a hike and writing it back changed is one step: a hike can come from the watch while Apple Health answers.
    private static let changes = Mutex(())
    public let root: URL
    /// For what may not be half done.
    var disk = Disk()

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
        return folders.compactMap(read).sorted { $0.startedAt > $1.startedAt }
    }

    /// The hike as it is saved now. Nil when it was deleted.
    public func saved(_ id: HikeRecording.ID) -> HikeRecording? {
        read(root.appending(path: id.uuidString, directoryHint: .isDirectory))
    }

    /// Whether it is there, also when it can't be read.
    func hasFolder(_ id: HikeRecording.ID) -> Bool {
        FileManager.default.fileExists(atPath: root.appending(path: id.uuidString).path)
    }

    private func read(_ folder: URL) -> HikeRecording? {
        guard let data = try? Data(contentsOf: folder.appending(path: Self.infoFile)) else { return nil }
        return try? JSONDecoder().decode(HikeRecording.self, from: data)
    }

    /// Notes where a finished hike is in Apple Health. False when it was deleted meanwhile, which must not bring it
    /// back, or has another workout, such as that of the watch, which stays.
    func note(healthWorkout: UUID, of id: HikeRecording.ID) throws -> Bool {
        try Self.changes.withLock { _ in
            guard var recording = saved(id), recording.healthWorkout ?? healthWorkout == healthWorkout else {
                return false
            }
            recording.healthWorkout = healthWorkout
            guard try rewrite(recording) else { return false }
            // Settled in the same step: a workout from the watch that comes next unsettles it again.
            try? settleInHealth(id)
            return true
        }
    }

    /// The watch has saved this hike as a workout. That one counts, as it has the heart rate. On the iPhone `HealthSaver`
    /// then removes the one it may have saved itself. False when the hike isn't here any more, which must not bring it
    /// back.
    @discardableResult
    public func note(workoutOfWatch workout: UUID, of id: HikeRecording.ID) throws -> Bool {
        try Self.changes.withLock { _ in try take(workoutOfWatch: workout, of: id) }
    }

    private func take(workoutOfWatch workout: UUID, of id: HikeRecording.ID) throws -> Bool {
        guard var recording = saved(id) else { return false }
        if recording.healthWorkout == workout { return true }
        // First, so that being cut off now can't leave two. Before the iPhone saves one, `HealthSaver` sets the mark. It
        // says which workout stays, as the hike can be deleted here before the other one is gone.
        if recording.healthWorkout != nil || FileManager.default.fileExists(atPath: mark(of: id).path) {
            try disk.write(Data(workout.uuidString.utf8), to: mark(of: id))
        }
        recording.take(workoutOfWatch: workout)
        return try rewrite(recording)
    }

    /// False when it was deleted meanwhile: without its folder this fails.
    private func rewrite(_ recording: HikeRecording) throws -> Bool {
        do {
            try disk.write(JSONEncoder().encode(recording), to: folder(of: recording).appending(path: Self.infoFile))
        } catch {
            if saved(recording.id) == nil { return false }
            throw error
        }
        return true
    }

    /// Hikes that may be in Apple Health without a note of it. Each is a file beside the hikes with the id in its name, so
    /// it stays when the hike is deleted. It is empty, or has the id of the watch's workout in it.
    var unsettledInHealth: [HikeRecording.ID] {
        ((try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "health" }
            .compactMap { UUID(uuidString: $0.deletingPathExtension().lastPathComponent) }
    }

    /// The hike, to save it in Apple Health now. Until that is settled there is a mark. Nil when it was deleted, or has a
    /// workout.
    func startSavingInHealth(_ id: HikeRecording.ID) throws -> HikeRecording? {
        try Self.changes.withLock { _ in
            guard let recording = saved(id), recording.healthWorkout == nil else { return nil }
            try Data().write(to: mark(of: id))
            return recording
        }
    }

    func settleInHealth(_ id: HikeRecording.ID) throws { try FileManager.default.removeItem(at: mark(of: id)) }

    /// What has to go from Apple Health of a hike with a mark.
    enum Leftover: Equatable {
        /// Nothing, or not now: the hike has no workout yet, or can't be read.
        case nothing
        /// Every workout but this one, which is that of the watch.
        case others(than: UUID?)
    }

    /// Read in one step, as the workout of the watch can come at any moment. It stays true until the hike is deleted: nothing
    /// brings that back, and the watch saves it as one workout.
    func leftover(of id: HikeRecording.ID) -> Leftover { Self.changes.withLock { _ in readLeftover(of: id) } }

    private func readLeftover(of id: HikeRecording.ID) -> Leftover {
        guard let recording = saved(id) else {
            if hasFolder(id) { return .nothing }
            // Whoever deleted the hike only here wanted to keep the workout there.
            return .others(than: (try? String(contentsOf: mark(of: id), encoding: .utf8)).flatMap(UUID.init))
        }
        guard let workout = recording.healthWorkout else { return .nothing }
        if recording.isWorkoutOfWatch == true { return .others(than: workout) }
        // Its own, which is noted. Only the mark was left.
        try? settleInHealth(id)
        return .nothing
    }

    /// `leftover` is gone from Apple Health. The mark stays when there is something else to remove by now, as when the hiker
    /// has deleted the hike there too meanwhile.
    func settleInHealth(_ id: HikeRecording.ID, without leftover: Leftover) throws {
        try Self.changes.withLock { _ in if readLeftover(of: id) == leftover { try settleInHealth(id) } }
    }

    private func mark(of id: HikeRecording.ID) -> URL { root.appending(path: "\(id.uuidString).health") }

    /// - Parameter alsoFromHealth: It was to go from Apple Health too. When the workout of the watch has come since
    ///   `recording` was read, `HealthSaver` removes that as well, as far as the iPhone may.
    public func delete(_ recording: HikeRecording, alsoFromHealth: Bool = false) throws {
        try Self.changes.withLock { _ in
            if alsoFromHealth, let now = saved(recording.id), now.healthWorkout != recording.healthWorkout {
                try disk.write(Data(), to: mark(of: recording.id))
            }
            try FileManager.default.removeItem(at: folder(of: recording))
        }
    }

    /// All but those under way. One without its file isn't among them: it is still coming from the watch, and has a receipt, so
    /// it would never come again.
    func savedOrDamaged() -> [HikeRecording.ID] {
        let folders = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        return folders.compactMap { folder in
            guard let id = UUID(uuidString: folder.lastPathComponent),
                FileManager.default.fileExists(atPath: folder.appending(path: Self.infoFile).path)
            else { return nil }
            return read(folder).map { $0.endedAt != nil } ?? true ? id : nil
        }
    }

    func deleteFolder(of id: HikeRecording.ID) throws {
        try Self.changes.withLock { _ in
            try FileManager.default.removeItem(at: root.appending(path: id.uuidString, directoryHint: .isDirectory))
        }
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

    /// Saves a hike from the watch. One that came before stays as it is here, also when it was deleted since: the watch
    /// sends it again until it knows that it has arrived. Only a workout that it has got since is taken over.
    ///
    /// Only when this returns is all of it on the disk for good, or was deleted here. It throws whenever anything could
    /// not be written, and then the watch has to keep the hike.
    ///
    /// The receipt comes before the hike is on the list, so whatever the hiker can delete has one and doesn't come back.
    /// It alone doesn't say that the hike is here: one that was cut off has its folder, and a deleted one has none.
    public func receive(_ parcel: HikeParcel) throws {
        try Self.changes.withLock { _ in
            let recording = parcel.recording
            let received = try received()
            let isKnown = received.contains(recording.id)
            func giveReceipt() throws {
                if isKnown { return }
                try disk.write(
                    JSONEncoder().encode(received + [recording.id]), to: root.appending(path: Self.receivedFile))
            }
            if saved(recording.id) != nil {
                if let workout = recording.healthWorkout { _ = try take(workoutOfWatch: workout, of: recording.id) }
                return try giveReceipt()
            }
            if isKnown, !hasFolder(recording.id) { return }
            let folder = folder(of: recording)
            try disk.makeFolder(folder)
            try disk.write(parcel.gps, to: gpsFile(of: recording))
            try giveReceipt()
            // Last, as only this puts it on the list.
            try disk.write(JSONEncoder().encode(recording), to: folder.appending(path: Self.infoFile))
        }
    }

    /// Throws when there are receipts that can't be read now: the next one would replace them all.
    private func received() throws -> [UUID] {
        let file = root.appending(path: Self.receivedFile)
        guard FileManager.default.fileExists(atPath: file.path) else { return [] }
        let data = try Data(contentsOf: file)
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
        closed.end(tracker.end(at: lastTime(of: recording, fixes)))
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

    /// The same line to make a route of: in its pieces, and those that a drive lies between apart from each other.
    public func walks(of recording: HikeRecording) throws -> [[[Coordinate]]] {
        replay(try track(of: recording), of: recording).walks
    }

    /// The tracker as it was after the last saved fix and break.
    public func tracker(
        of recording: HikeRecording, on graph: TrailGraph, along course: RouteCourse? = nil
    ) throws -> HikeTracker {
        replay(try fixes(of: recording), of: recording, on: graph, along: course)
    }

    /// - Parameter onStep: Shown the tracker at the time of each fix, and at both ends of each break.
    func replay(
        _ fixes: [GPSFix], of recording: HikeRecording, on graph: TrailGraph = TrailGraph(lines: []),
        along course: RouteCourse? = nil, onStep: (_ time: Double, _ tracker: HikeTracker) -> Void = { _, _ in }
    ) -> HikeTracker { Self.replay(fixes, of: recording, on: graph, along: course, onStep: onStep) }

    static func replay(
        _ fixes: [GPSFix], of recording: HikeRecording, on graph: TrailGraph = TrailGraph(lines: []),
        along course: RouteCourse? = nil, onStep: (_ time: Double, _ tracker: HikeTracker) -> Void = { _, _ in }
    ) -> HikeTracker {
        // The pace it began with, and not what has been learned since.
        let pace = recording.pace ?? .rule
        var tracker =
            recording.hasNoTrail
            ? HikeTracker(withoutTrailFrom: recording.startedAt, pace: pace)
            : HikeTracker(graph: graph, startedAt: recording.startedAt, course: course, pace: pace)
        var pauses = (recording.pauses ?? [])[...]
        /// The breaks up to `time`, in the order in which they came.
        func takeBreaks(until time: Double) {
            while let pause = pauses.first, pause.from < time {
                tracker.pause(at: pause.from)
                onStep(pause.from, tracker)
                guard let to = pause.to, to <= time else { return }
                tracker.goOn(at: to)
                onStep(to, tracker)
                pauses.removeFirst()
            }
        }
        for fix in fixes {
            takeBreaks(until: fix.t)
            tracker.ingest(fix)
            onStep(fix.t, tracker)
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
