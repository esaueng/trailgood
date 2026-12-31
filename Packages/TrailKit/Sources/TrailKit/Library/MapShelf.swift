import Foundation

/// What a watch says about its maps from close up, for the iPhone to know which to send. An older watch app says nothing of it.
public struct MapWord: Sendable, Hashable {
    /// The hash of the map it has, by region. It can be an older one than the newest.
    public var has: [Region.ID: String]
    /// The hashes of those it would take now: its own trails name them, and it doesn't have them. So the trails that name a new map
    /// are always there before it.
    public var wants: Set<String>
    /// How much more it has room for, MB. No more than `most`, or it would be another word each time. Below zero it is what has to be free
    /// before there is any.
    public var room: Int
    /// The version of the app there.
    public var app: String

    /// More than all maps of the state take.
    static let most = 200

    init(has: [Region.ID: String] = [:], wants: Set<String> = [], room: Int = most, app: String = "") {
        (self.has, self.wants, self.room, self.app) = (has, wants, room, app)
    }

    /// For WatchConnectivity.
    public var message: [String: Any] { ["has": has, "wants": wants.sorted(), "room": room, "app": app] }

    public init?(message: [String: Any]?) {
        guard let has = message?["has"] as? [Region.ID: String], let wants = message?["wants"] as? [String],
            let room = message?["room"] as? Int
        else { return nil }
        self.init(has: has, wants: Set(wants), room: room, app: message?["app"] as? String ?? "")
    }
}

extension Edition {
    /// The maps for the watch, in the order of the index. That is the same for everyone.
    var watchMaps: [(region: Region.ID, file: AppFile)] {
        regions.compactMap { region in region.watch.map { (region.id, $0) } }
    }
}

/// The maps of the regions from close up that are on the watch.
///
/// ```
/// <region>.<sha256>.pmtiles    a map that was checked, whole
/// new/<sha256>.<UUID>          what the iPhone has sent and nobody has looked at yet
/// ```
///
/// That something came from the iPhone is no reason to trust it: a map is only used once its SHA-256 is one that the signed index of
/// the trails in use names. It gets its place in one step, so being cut off anywhere leaves either no map there or a whole one.
public struct MapShelf: Sendable {
    let folder: URL
    /// What has stopped the app is left aside.
    let notes: StepNotes?
    var disk = Disk()
    var space = FreeSpace()

    private var new: URL { folder.appending(path: "new", directoryHint: .isDirectory) }

    /// - Parameter folder: Nothing else uses it.
    public init(folder: URL, notes: StepNotes? = nil) { (self.folder, self.notes) = (folder, notes) }

    /// What the name of a map says.
    private struct Name {
        var region: Region.ID
        var hash: String

        init?(_ url: URL) {
            guard let parts = url.lastPathComponent.wholeMatch(of: /([a-z0-9\-]{1,60})\.([0-9a-f]{64})\.pmtiles/) else {
                return nil
            }
            (region, hash) = (String(parts.1), String(parts.2))
        }
    }

    private func place(of file: AppFile, _ region: Region.ID) -> URL {
        folder.appending(path: "\(region).\(file.sha256).pmtiles")
    }

    private func isAside(_ hash: String) -> Bool { notes?.isAside(.init(.map, hash)) == true }

    // MARK: What there is

    /// The maps to draw from. None that has stopped the app.
    public var files: [URL] {
        disk.contents(of: folder).filter { url in Name(url).map { !isAside($0.hash) } ?? false }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    /// What this watch has and what it would take. It only looks at names and sizes, but that is on the disk, so never on the main thread.
    /// - Parameter isOn: Whether the hiker wants these maps here at all.
    @concurrent
    public func word(for edition: Edition, isOn: Bool) async -> MapWord { wordNow(for: edition, isOn: isOn) }

    func wordNow(for edition: Edition, isOn: Bool) -> MapWord {
        let maps = edition.watchMaps
        var has: [Region.ID: String] = [:]
        for name in files.compactMap(Name.init) {
            let newest = maps.first { $0.region == name.region }?.file.sha256
            if has[name.region] == nil || name.hash == newest { has[name.region] = name.hash }
        }
        let wants = isOn ? maps.filter { has[$0.region] != $0.file.sha256 && !isAside($0.file.sha256) } : []
        let free = Double(space.bytes(folder) ?? .max)
        return MapWord(
            has: has, wants: Set(wants.map(\.file.sha256)),
            room: Int(min(Double(MapWord.most), ((free - Double(FreeSpace.keptOnWatch)) / 1e6).rounded(.down))),
            app: notes?.build ?? "")
    }

    /// Something has come that nobody has looked at yet.
    var hasNew: Bool { !disk.contents(of: new).isEmpty }

    // MARK: From the iPhone

    /// To be called right where the system hands over a map, as it removes that right after. It only puts it aside, also during a hike:
    /// `tidy` does the rest.
    /// - Parameter hash: What the iPhone says it is.
    public func keep(_ file: URL, as hash: String?) throws {
        let thing = hash.map { StepNotes.Thing(.map, $0) } ?? .file(.map, file)
        // The system hands it over each time the app opens, until this has returned once.
        if notes?.isAside(thing) == true { throw LibraryProblem.damaged("map") }
        let step = notes?.begin(.keepMap, [thing])
        defer { step?.end() }
        // It is on this disk already, so this is about what comes after it.
        try space.check(for: 1, keeping: FreeSpace.keptOnWatch, at: file)
        try disk.makeFolder(folder)
        try disk.excludeFromBackups(folder)
        try disk.makeFolder(new)
        try disk.take(file, to: new.appending(path: "\(thing.name).\(UUID().uuidString)"))
    }

    /// Takes in what has come, if it is one of the maps that `edition` names, and removes what is of no use any more. A map from before
    /// stays until the newer one of its region is here.
    ///
    /// It reads each new map once, in small pieces and never on the main thread. Not to be called during a hike, nor twice at the same
    /// time. When a hike begins the task is to be cancelled: what isn't done yet waits then.
    /// - Returns: Whether there are other maps now than before.
    @concurrent
    public func tidy(for edition: Edition, isOn: Bool) async throws -> Bool {
        let before = files
        let maps = edition.watchMaps
        for file in disk.contents(of: new).sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            try Task.checkCancellation()
            if isOn {
                do { try take(file, maps) } catch let error as CancellationError { throw error } catch {
                    // Such as on a full watch. The iPhone learns from the next word that it is still missing.
                }
            }
            // Also when it was of no use: what is wrong with it stays wrong.
            try? disk.remove(file)
        }
        for url in disk.contents(of: folder) where url.lastPathComponent != new.lastPathComponent {
            if !isOn || !isNeeded(url, in: edition, maps) { try? disk.remove(url) }
        }
        if !maps.isEmpty {
            notes?.forget { thing in thing.kind == .map && !maps.contains { $0.file.sha256 == thing.name } }
        }
        return files != before
    }

    private func take(_ file: URL, _ maps: [(region: Region.ID, file: AppFile)]) throws {
        let size = disk.size(of: file)
        // Half a file isn't worth reading.
        guard maps.contains(where: { $0.file.bytes == size }) else { return }
        let said = StepNotes.Thing(.map, String(file.lastPathComponent.prefix { $0 != "." }))
        if notes?.isAside(said) == true { return }
        let step = notes?.begin(.takeMap, [said])
        defer { step?.end() }
        let hash = try disk.sha256(of: file)
        guard let map = maps.first(where: { $0.file.sha256 == hash }), map.file.bytes == size, !isAside(hash) else {
            return
        }
        let place = place(of: map.file, map.region)
        guard disk.size(of: place) != size else { return }
        try space.check(for: 1, keeping: FreeSpace.keptOnWatch, at: folder)
        try disk.renameForGood(file, to: place)
    }

    /// Whether a file has a place here now.
    private func isNeeded(_ url: URL, in edition: Edition, _ maps: [(region: Region.ID, file: AppFile)]) -> Bool {
        // What a crash has left, and what was never checked.
        guard let name = Name(url), !isAside(name.hash) else { return false }
        // An index that names no map at all takes none away: most likely they could not be made this time.
        if maps.isEmpty { return true }
        guard let newest = maps.first(where: { $0.region == name.region })?.file else { return false }
        if name.hash == newest.sha256 { return disk.size(of: url) == newest.bytes }
        return disk.size(of: place(of: newest, name.region)) != newest.bytes
    }

    // MARK: On the screen

    /// The note that a map is being drawn. Nil for one that isn't from here, such as that of the state in the app: without it there would be
    /// no map left.
    public func begin(drawing url: URL) -> StepNotes.Step? {
        Name(url).flatMap { notes?.begin(.drawMap, [.init(.map, $0.hash)], isQuick: true) }
    }
}
