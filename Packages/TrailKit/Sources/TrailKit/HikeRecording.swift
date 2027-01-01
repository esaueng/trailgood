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
    /// The trail it began on couldn't be opened any more, and since then it goes on without one. For as long as it lasts the hiker has
    /// to be told. Nil in every other hike.
    public private(set) var hasLostTrail: Bool?
    /// The workout in Apple Health that this hike is saved as. Nil when it isn't there.
    public var healthWorkout: UUID?
    /// Whether the watch saved that workout. The iPhone may not be able to remove it then: Apple only says that an app can
    /// delete what it saved itself, and not whether that goes for its watch app too.
    public private(set) var isWorkoutOfWatch: Bool?

    /// Who has recorded which part. Nil in hikes from before the watch and the iPhone could share one.
    public private(set) var stretches: [Stretch]?
    /// How many fixes it has, noted when it ended. Nil before that, and in hikes from before this was noted.
    public private(set) var fixes: Int?
    /// Nobody has said when it ended. It was only closed after its last fix, as it didn't go on here, so what the other device says of
    /// its end counts more.
    public private(set) var isEndGuessed: Bool?
    /// The watch has a workout of this hike and will say which. Until then, Unix seconds, the iPhone saves none itself.
    public var workoutComesUntil: Double?

    /// What it was saved as in Apple Health before the other device brought more of it. It has to go from there first.
    var staleWorkout: UUID?

    /// Only on the watch, or for what came from there.
    mutating func take(workoutOfWatch workout: UUID) {
        (healthWorkout, isWorkoutOfWatch, workoutComesUntil) = (workout, true, nil)
    }

    /// Who records it. Nil in a hike from before there were stretches.
    public var writer: HikeSide? { stretches?.last?.by }

    public mutating func beginStretch(by side: HikeSide, after fixes: Int) {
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
            over: endedAt.map {
                Over(at: $0, distance: distance ?? 0, movingTime: movingTime, isGuess: isEndGuessed)
            })
    }

    /// The other device knows that it was then.
    mutating func confirmEnd() { isEndGuessed = nil }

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
        isEndGuessed = over?.isGuess
        if over != nil { pace = nil }
    }

    /// The same before it was over, as what isn't saved yet doesn't count.
    public func goingOn(with pace: PersonalPace?) -> HikeRecording {
        var recording = self
        (recording.endedAt, recording.distance, recording.movingTime, recording.fixes) = (nil, nil, nil, nil)
        (recording.isEndGuessed, recording.pace) = (nil, pace)
        return recording
    }

    /// Where another copy of it is in Apple Health. The iPhone saves this one anew, and the watch's own workout stays.
    mutating func keepHealth(of old: HikeRecording) {
        if let workout = old.healthWorkout, old.isWorkoutOfWatch == true {
            if healthWorkout == nil { take(workoutOfWatch: workout) }
        } else if healthWorkout == nil {
            staleWorkout = old.healthWorkout
        } else {
            // `take(workoutOfWatch:)` comes next, and sees to the one there was.
            (healthWorkout, isWorkoutOfWatch) = (old.healthWorkout, nil)
        }
        if healthWorkout == nil { workoutComesUntil = workoutComesUntil ?? old.workoutComesUntil }
        staleWorkout = staleWorkout ?? old.staleWorkout
    }

    /// The same for what comes from the other device while the hike goes on, as that doesn't know of it.
    public mutating func keepNotes(of old: HikeRecording) {
        guard healthWorkout == nil, staleWorkout == nil else { return }
        (healthWorkout, isWorkoutOfWatch) = (old.healthWorkout, old.isWorkoutOfWatch)
        (staleWorkout, workoutComesUntil) = (old.staleWorkout, workoutComesUntil ?? old.workoutComesUntil)
    }

    /// Only while it is handed from one device to the other.
    mutating func take(route: Route?) { self.route = route }

    /// A part of the hike as one of its own, only to measure how far the hiker went in it.
    static func part(from time: Double, pauses: [Pause]) -> HikeRecording {
        var part = HikeRecording(hike: .withoutTrail(named: ""), startedAt: time)
        part.pauses = pauses.filter { $0.to ?? .infinity > time }
        return part
    }

    /// The beginnings and ends of the breaks, in their order.
    public var edges: [(at: Double, isPause: Bool)] {
        (pauses ?? []).flatMap { pause in [(pause.from, true)] + (pause.to.map { [($0, false)] } ?? []) }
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

    /// - Parameters:
    ///   - fixes: How many it has.
    ///   - isGuess: Whether nobody has said that it was then.
    public mutating func end(_ end: HikeTracker.End, fixes: Int? = nil, isGuess: Bool = false) {
        (endedAt, distance, movingTime, pace) = (end.at, end.distance, end.movingTime, nil)
        (self.fixes, isEndGuessed) = (fixes, isGuess ? true : nil)
    }

    /// Whether it began on the trails of `edition`. On others it can't go on: a trail with the same name can be somewhere
    /// else there, and then the way and the warnings would be wrong. One without a trail can go on with any.
    public func began(on edition: Edition) -> Bool { hasNoTrail || self.edition == edition.number }

    /// The hiker went wherever they liked, without a trail or a route.
    public var hasNoTrail: Bool { hikeID == Hike.ownWay }

    /// The same hike, that goes on as one without a trail: nobody can say any more where its trail is. Its name stays.
    public var withoutTrail: HikeRecording {
        var recording = self
        (recording.hikeID, recording.route, recording.hasLostTrail) = (Hike.ownWay, nil, true)
        return recording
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

    /// Too little to be worth keeping, most likely started by accident: m and s.
    public static func isTiny(distance: Double, duration: Double) -> Bool { distance < 100 && duration < 600 }
}

public struct HikeStore: Sendable {
    private static let infoFile = "hike.json"
    /// The hikes that came from another device.
    private static let receivedFile = "received.json"
    /// The hikes that were deleted here, and how much there was of them.
    private static let goneFile = "gone.json"
    /// Of a hike under way: what the other device needs to follow it.
    private static let paperFile = "trail.gz"
    /// And what newer trails list as closed on it.
    private static let closuresFile = "closures.gz"
    /// Beside the hikes: one as it is to be from now on, until all of it is there. What was cut off counts for nothing.
    private static let nextFolder = "Next"
    /// The file from the watch of a hike that still goes on here.
    private static let waitingFile = "watch.hike"
    /// A way on that isn't the hike, as the other device had recorded more. It stays until the hike is saved.
    private static let asideName = "aside-"
    /// A hike cut off no longer ago than this, s, goes on by itself. After longer it may have been forgotten.
    private static let goesOnFor = 3600.0
    /// Reading a hike and writing it back changed is one step: a hike can come from the watch while Apple Health answers.
    static let changes = Mutex(())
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
        guard recording.endedAt != nil else { return }
        // What was only for the time of the hike.
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        for file in files
        where [Self.paperFile, Self.closuresFile].contains(file.lastPathComponent)
            || file.lastPathComponent.hasPrefix(Self.asideName)
        {
            try? FileManager.default.removeItem(at: file)
        }
    }

    // MARK: A hike that two devices have

    public func save(_ paper: HikePaper, of id: HikeRecording.ID) throws {
        try disk.write(
            paper.data,
            to: root.appending(path: id.uuidString, directoryHint: .isDirectory).appending(path: Self.paperFile))
    }

    /// What the other device needs to follow a hike under way. It is also what this one goes on with after a restart: the
    /// trails can have changed since.
    public func paper(of id: HikeRecording.ID) -> HikePaper? {
        let folder = root.appending(path: id.uuidString, directoryHint: .isDirectory)
        return (try? Data(contentsOf: folder.appending(path: Self.paperFile))).map { HikePaper(.hike, data: $0) }
    }

    /// What was found to be closed on a hike under way, in that order. It is beside the trail, which stays as it was when the hike began.
    public func save(_ learned: [LearnedClosures], of id: HikeRecording.ID) throws {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        try disk.write(
            Gzip.compress(encoder.encode(learned)),
            to: root.appending(path: id.uuidString, directoryHint: .isDirectory).appending(path: Self.closuresFile))
    }

    public func learned(of id: HikeRecording.ID) -> [LearnedClosures] {
        let folder = root.appending(path: id.uuidString, directoryHint: .isDirectory)
        guard let data = try? Data(contentsOf: folder.appending(path: Self.closuresFile)),
            let list = try? Gzip.decompressAvailable(data).data
        else { return [] }
        return (try? PropertyListDecoder().decode([LearnedClosures].self, from: list)) ?? []
    }

    /// The hike with all of its fixes, as they were recorded.
    public func copy(of recording: HikeRecording) throws -> HikeCopy {
        try repair(recording)
        return HikeCopy(recording, lines: try gpsLines(of: recording))
    }

    /// Puts a hike from the other device in place of what there is of it here. What only this device had recorded stays beside it
    /// until the hike is saved. When this throws, or is cut off, all is as it was before. With photos it follows the whole recording
    /// again, so then not on the main thread.
    ///
    /// - Parameter paper: For a hike that wasn't here before, or is no longer open.
    /// - Returns: The hike as it is saved now, with what is noted here about Apple Health.
    @discardableResult
    public func take(_ copy: HikeCopy, _ paper: HikePaper? = nil) throws -> HikeRecording {
        try replacing { times in
            var recording = copy.recording
            var aside: String?
            if let old = saved(recording.id) {
                recording.keepHealth(of: old)
                // One that can't be read is something of its own too.
                let lines = try? gpsLines(of: old)
                let outline = old.outline(fixes: lines?.count)
                if lines.map({ $0.count > outline.common(with: copy.outline).fixes }) ?? true {
                    aside = "\(Self.asideName)\(outline.end).gz"
                }
            }
            try replace(with: recording, copy.lines, paper, aside: aside, times: times)
            return recording
        }
    }

    /// In one step, so that the fixes never belong to another copy of the hike than what is said about them, and its photos are
    /// where they belong on the new line. Only within `replacing`.
    private func replace(
        with recording: HikeRecording, _ lines: [RawFormat.GPSLine], _ paper: HikePaper? = nil, aside: String? = nil,
        times: NewTimes?
    ) throws {
        let (folder, gps) = (folder(of: recording), RawFormat.Stream.gps.gzippedFileName)
        // One that is there and can't be read would be replaced without its photos.
        let old = try disk.list(folder)
        let places = try check(times, for: recording, lines)
        let all = root.appending(path: Self.nextFolder, directoryHint: .isDirectory)
        let next = all.appending(path: recording.id.uuidString, directoryHint: .isDirectory)
        try disk.remove(next)
        do {
            try disk.makeFolder(all)
            try disk.makeFolder(next)
            for file in old ?? [] where file.lastPathComponent != Self.infoFile && file.pathExtension != "new" {
                let isGPS = file.lastPathComponent == gps
                guard let name = isGPS ? aside : file.lastPathComponent else { continue }
                try disk.copy(file, to: next.appending(path: name))
            }
            if let places { try placePhotos(in: next, on: places) }
            if let paper { try disk.write(paper.data, to: next.appending(path: Self.paperFile)) }
            if !lines.isEmpty {
                let file = next.appending(path: gps)
                try disk.write(HikeWord.pack(lines), to: file)
                guard try Self.readGPS(Data(contentsOf: file)) == lines else { throw CocoaError(.fileWriteUnknown) }
            }
            try disk.write(JSONEncoder().encode(recording), to: next.appending(path: Self.infoFile))
            if old != nil {
                try disk.swap(next, folder)
            } else {
                try disk.rename(next, to: folder)
            }
        } catch {
            try? disk.remove(next)
            throw error
        }
        try? disk.remove(next)
    }

    /// What a replacement has left that was cut off: it has the walk and the photos of the hike, as it was or as it was to be. Only
    /// while `changes` is locked, so that it is never one that is going on.
    func removeNext(of id: HikeRecording.ID) throws {
        let all = root.appending(path: Self.nextFolder, directoryHint: .isDirectory)
        for left in try disk.list(all) ?? [] where left.lastPathComponent == id.uuidString { try disk.remove(left) }
    }

    /// The same of all hikes.
    ///
    /// - Returns: Those of which something is still there.
    @discardableResult
    public func tidyReplacements() -> [HikeRecording.ID] {
        let all = root.appending(path: Self.nextFolder, directoryHint: .isDirectory)
        return Self.changes.withLock { _ in
            disk.contents(of: all).filter { (try? disk.remove($0)) == nil }
                .compactMap { UUID(uuidString: $0.lastPathComponent) }
        }
    }

    /// What there is here of a hike that isn't open.
    public func known(_ id: HikeRecording.ID) -> HikePair.Known? {
        if let recording = saved(id), let copy = try? copy(of: recording) { return .copy(copy, paper(of: id)) }
        return gone().first { $0.id == id }.map { .dropped($0) }
    }

    private func gone() -> [HikeOutline] {
        (try? Data(contentsOf: root.appending(path: Self.goneFile))).flatMap {
            try? JSONDecoder().decode([HikeOutline].self, from: $0)
        } ?? []
    }

    /// Before it is deleted: the other device can still have it, and must not bring it back.
    private func remember(_ recording: HikeRecording) throws {
        guard recording.stretches != nil else { return }
        var outline = recording.outline(fixes: (try? gpsLines(of: recording).count) ?? recording.fixes)
        let at = recording.endedAt ?? Date.now.timeIntervalSince1970
        outline.over = .init(at: at, distance: recording.distance ?? 0, isDropped: true)
        let list = (gone().filter { $0.id != outline.id } + [outline]).suffix(100)
        try disk.write(JSONEncoder().encode(Array(list)), to: root.appending(path: Self.goneFile))
    }

    /// The watch keeps this hike as a workout and will say which, so the iPhone saves none itself until then.
    public func expectWorkout(of id: HikeRecording.ID, until time: Double) {
        _ = try? Self.changes.withLock { _ in
            guard var recording = saved(id), recording.healthWorkout == nil else { return }
            recording.workoutComesUntil = time
            _ = try rewrite(recording)
        }
    }

    /// The file from the watch that came while the hike still went on here.
    public func waitingParcel(of id: HikeRecording.ID) -> HikeParcel? {
        let folder = root.appending(path: id.uuidString, directoryHint: .isDirectory)
        return try? HikeParcel(contentsOf: folder.appending(path: Self.waitingFile))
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
            (recording.healthWorkout, recording.staleWorkout) = (healthWorkout, nil)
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
    /// - Parameter isElsewhere: The other device has it now, so this one only lets go of its copy.
    public func delete(
        _ recording: HikeRecording, alsoFromHealth: Bool = false, isElsewhere: Bool = false
    ) throws {
        try Self.changes.withLock { _ in
            // On a full disk it is better to delete it than to remember it.
            if !isElsewhere { try? remember(saved(recording.id) ?? recording) }
            if alsoFromHealth, let now = saved(recording.id),
                now.healthWorkout != recording.healthWorkout || now.staleWorkout != nil
            {
                try disk.write(Data(), to: mark(of: recording.id))
            }
            try removeNext(of: recording.id)
            try removeAll(photosOf: recording.id)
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
            if let recording = saved(id) { try? remember(recording) }
            try removeNext(of: id)
            try removeAll(photosOf: id)
            try FileManager.default.removeItem(at: root.appending(path: id.uuidString, directoryHint: .isDirectory))
        }
    }

    /// Appends fixes to `recording`. One cut off mid-write is repaired first, so nothing after it is lost.
    public func writer(for recording: HikeRecording) throws -> RawStreamWriter {
        try repair(recording)
        return RawStreamWriter(stream: .gps, folder: folder(of: recording))
    }

    /// The same for one that was just taken from the other device, so it is whole.
    public func writer(forTaken copy: HikeCopy) -> RawStreamWriter {
        RawStreamWriter(stream: .gps, folder: folder(of: copy.recording))
    }

    private func repair(_ recording: HikeRecording) throws {
        try RawStreamRepair.repair(gpsFile(of: recording))
    }

    func gpsFile(of recording: HikeRecording) -> URL {
        folder(of: recording).appending(path: RawFormat.Stream.gps.gzippedFileName)
    }

    /// All there is of a finished hike, to hand to another device.
    public func parcel(of recording: HikeRecording) throws -> HikeParcel {
        try repair(recording)
        let url = gpsFile(of: recording)
        let hasFixes = FileManager.default.fileExists(atPath: url.path)
        return HikeParcel(recording: recording, gps: hasFixes ? try Data(contentsOf: url) : Data())
    }

    /// Saves a hike from the watch. Of one that is here already the better copy stays, as `HikeBranch` says, and never a second
    /// one. One that was deleted here stays away: the watch sends it again until it knows that it has arrived. Only when the
    /// hiker has walked on with the watch since does it come back.
    ///
    /// Only when this returns true is all of it on the disk for good, or was deleted here. It throws whenever anything could
    /// not be written, and then the watch has to keep the hike.
    ///
    /// The receipt comes before the hike is on the list, so whatever the hiker can delete has one and doesn't come back.
    /// It alone doesn't say that the hike is here: one that was cut off has its folder, and a deleted one has none.
    ///
    /// - Parameter isOpen: Whether the app may have the hike open, if it isn't over here. When it doesn't, the file finishes it.
    /// - Returns: False while the hike still goes on here. The file is kept, to be received again once it is over.
    @discardableResult
    public func receive(_ parcel: HikeParcel, isOpen: Bool = true) throws -> Bool {
        try replacing { times in
            let recording = parcel.recording
            let received = try received()
            let isKnown = received.contains { $0.covers(recording) }
            func giveReceipt() throws {
                if isKnown { return }
                let others = received.filter { $0.id != recording.id }
                try disk.write(
                    JSONEncoder().encode(others + [Received(id: recording.id, end: recording.endedAt)]),
                    to: root.appending(path: Self.receivedFile))
            }
            let folder = folder(of: recording)
            if var here = saved(recording.id) {
                if here.endedAt == nil, !isOpen { here = try close(here) }
                guard here.endedAt != nil else {
                    let encoder = PropertyListEncoder()
                    encoder.outputFormat = .binary
                    try disk.write(encoder.encode(parcel), to: folder.appending(path: Self.waitingFile))
                    return false
                }
                try compare(here, with: parcel, times)
                if let workout = recording.healthWorkout {
                    _ = try take(workoutOfWatch: workout, of: recording.id)
                } else if var now = saved(recording.id), now.workoutComesUntil != nil {
                    // None comes any more, so the iPhone may save its own.
                    now.workoutComesUntil = nil
                    _ = try rewrite(now)
                }
                try giveReceipt()
                try? FileManager.default.removeItem(at: folder.appending(path: Self.waitingFile))
                return true
            }
            if !hasFolder(recording.id) {
                if let gone = gone().first(where: { $0.id == recording.id }) {
                    let copy = HikeCopy(recording, lines: Self.gpsLines(in: parcel.gps))
                    if copy.walked(after: gone.common(with: copy.outline).fixes) < HikeBranch.hikesOn {
                        try giveReceipt()
                        return true
                    }
                } else if isKnown {
                    return true
                }
            }
            try disk.makeFolder(folder)
            try disk.write(parcel.gps, to: gpsFile(of: recording))
            try giveReceipt()
            // Last, as only this puts it on the list.
            try disk.write(JSONEncoder().encode(recording), to: folder.appending(path: Self.infoFile))
            return true
        }
    }

    /// Two devices can have ended the same hike each by itself. What counts is what is in the files, and not only how much: once
    /// this is done the watch deletes its own.
    private func compare(_ here: HikeRecording, with parcel: HikeParcel, _ times: NewTimes?) throws {
        let theirs = HikeCopy(parcel.recording, lines: try Self.readGPS(parcel.gps))
        // What can't be read here is no reason to keep it.
        let mine = HikeCopy(here, lines: (try? gpsLines(of: here)) ?? [])
        if mine.isReplaced(by: theirs, from: .watch) {
            var recording = theirs.recording
            recording.keepHealth(of: here)
            return try replace(with: recording, theirs.lines(correctedBy: mine, from: .phone), times: times)
        }
        var here = here
        let isConfirmed = mine.isConfirmed(by: theirs)
        if isConfirmed { here.confirmEnd() }
        let lines = mine.lines(correctedBy: theirs, from: .watch)
        if lines != mine.lines { return try replace(with: here, lines, times: times) }
        if isConfirmed { _ = try rewrite(here) }
    }

    /// A hike that came from another device, and when it was over by then.
    private struct Received: Codable {
        var id: UUID
        /// Nil in a list from before this was noted.
        var end: Double?

        /// Whether all of `recording` was here. It can have gone on after it was over, and then only the device that sends it has the
        /// rest. Before this was noted no hike could: those don't say who recorded them.
        func covers(_ recording: HikeRecording) -> Bool {
            guard id == recording.id else { return false }
            guard let end else { return recording.stretches == nil }
            return recording.endedAt ?? .infinity <= end
        }
    }

    /// Throws when there are receipts that can't be read now: the next one would replace them all.
    private func received() throws -> [Received] {
        let file = root.appending(path: Self.receivedFile)
        guard FileManager.default.fileExists(atPath: file.path) else { return [] }
        let data = try Data(contentsOf: file)
        if let list = try? JSONDecoder().decode([Received].self, from: data) { return list }
        return ((try? JSONDecoder().decode([UUID].self, from: data)) ?? []).map { Received(id: $0) }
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
    @discardableResult
    public func close(_ recording: HikeRecording) throws -> HikeRecording {
        try repair(recording)
        let fixes = try fixes(of: recording)
        // Distance does not depend on the trail.
        let tracker = replay(fixes, of: recording)
        var closed = recording
        // The last one saved, even if too rough to count.
        closed.end(tracker.end(at: lastTime(of: recording, fixes)), isGuess: true)
        try save(closed)
        return closed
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
    public func walks(of recording: HikeRecording) throws -> [[WalkedPiece]] {
        replay(try track(of: recording), of: recording).walks
    }

    /// What a hike learned while it was under way, over the trail it began with.
    public typealias Later = (hike: Hike, learned: [LearnedClosures])

    /// The tracker as it was after the last saved fix and break.
    /// - Parameters:
    ///   - later: It is told of these again when the hike was, so that it knows what the hiker has been warned of.
    ///   - onStep: Shown the tracker at the time of each fix, and at both ends of each break.
    public func tracker(
        of recording: HikeRecording, on graph: TrailGraph, along course: RouteCourse? = nil, later: Later? = nil,
        onStep: (_ time: Double, _ tracker: HikeTracker) -> Void = { _, _ in }
    ) throws -> HikeTracker {
        Self.replay(try fixes(of: recording), of: recording, on: graph, along: course, later: later, onStep: onStep)
    }

    /// The same of a hike from the other device, before it is on the disk. So nothing can go wrong any more once it is.
    public func tracker(
        of copy: HikeCopy, on graph: TrailGraph, along course: RouteCourse? = nil, later: Later? = nil,
        onStep: (_ time: Double, _ tracker: HikeTracker) -> Void = { _, _ in }
    ) -> HikeTracker {
        Self.replay(
            copy.lines.map(\.fix), of: copy.recording, on: graph, along: course, later: later, onStep: onStep)
    }

    /// - Parameter onStep: Shown the tracker at the time of each fix, and at both ends of each break.
    func replay(
        _ fixes: [GPSFix], of recording: HikeRecording, on graph: TrailGraph = TrailGraph(lines: []),
        along course: RouteCourse? = nil, onStep: (_ time: Double, _ tracker: HikeTracker) -> Void = { _, _ in }
    ) -> HikeTracker { Self.replay(fixes, of: recording, on: graph, along: course, onStep: onStep) }

    static func replay(
        _ fixes: [GPSFix], of recording: HikeRecording, on graph: TrailGraph = TrailGraph(lines: []),
        along course: RouteCourse? = nil, later: Later? = nil,
        onStep: (_ time: Double, _ tracker: HikeTracker) -> Void = { _, _ in }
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
        var learned = (later?.learned ?? [])[...]
        var toldAt: Double?
        /// What was found to be closed before `time`, each after the breaks until then.
        func learn(until time: Double) {
            while let hike = later?.hike {
                if let told = toldAt, told < min(time, learned.first?.at ?? .infinity) {
                    takeBreaks(until: told)
                    tracker.hasTicked()
                    toldAt = nil
                }
                guard let next = learned.first, next.at < time else { return }
                takeBreaks(until: next.at)
                let now = hike.with(next.closures)
                tracker.learn(
                    TrailGraph(hike: now), keepsWalk: now.course != nil, mayHaveMoved: next.mayHaveMoved)
                toldAt = next.toldAt
                learned.removeFirst()
            }
        }
        for fix in fixes {
            learn(until: fix.t)
            takeBreaks(until: fix.t)
            tracker.ingest(fix)
            onStep(fix.t, tracker)
        }
        learn(until: .infinity)
        takeBreaks(until: .infinity)
        return tracker
    }

    /// Every fix that was saved, in the order it was recorded, with `t` in Unix seconds.
    public func fixes(of recording: HikeRecording) throws -> [GPSFix] { try gpsLines(of: recording).map(\.fix) }

    private func gpsLines(of recording: HikeRecording) throws -> [RawFormat.GPSLine] {
        let url = gpsFile(of: recording)
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        return try Self.readGPS(Data(contentsOf: url))
    }

    private static func gpsLines(in gps: Data) -> [RawFormat.GPSLine] { (try? readGPS(gps)) ?? [] }

    static func readGPS(_ data: Data) throws -> [RawFormat.GPSLine] {
        // Empty when the app was killed before its first write finished.
        guard !data.isEmpty else { return [] }
        let text = try Gzip.decompressAvailable(data).data
        let decoder = JSONDecoder()
        return text.split(separator: 0x0A).compactMap { try? decoder.decode(RawFormat.GPSLine.self, from: Data($0)) }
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

    /// - Parameter hasTimes: Also when the hiker was where. Without them nobody can tell the day, or how fast they were.
    public static func string(name: String, fixes: [GPSFix], hasTimes: Bool = true) -> String {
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
            let time = hasTimes ? "<time>\(Date(timeIntervalSince1970: fix.t).formatted(.iso8601))</time>" : ""
            let height = fix.altitude.map { "<ele>\($0)</ele>" } ?? ""
            xml += "      <trkpt lat=\"\(fix.latitude)\" lon=\"\(fix.longitude)\">\(height)\(time)</trkpt>\n"
        }
        return xml + "    </trkseg>\n  </trk>\n</gpx>\n"
    }

    static func escape(_ text: String) -> String {
        text.replacing("&", with: "&amp;").replacing("<", with: "&lt;").replacing(">", with: "&gt;")
    }
}
