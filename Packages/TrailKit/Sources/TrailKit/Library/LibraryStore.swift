import CryptoKit
import Foundation
import WaterKit

/// The files of the library on the disk.
///
/// ```
/// edition.json     the signed index of the edition in use; missing while that is the one inside the app
/// next.json        a newer one, all of it here and checked, for when the hike has ended
/// before.json      only on the watch: the one from before, until the one in use has been on the screen
/// fetching.json    the one being downloaded
/// maps.json        which files are the map of which region
/// downloads.json   the maps the hiker asked for that aren't all here yet
/// watch.json       only on the phone: the map for the watch that isn't all here yet
/// files/           whole, checked files, named by what is in them
/// parts/           what has come of the others
/// parcels/         only on the watch: what the phone has sent and nobody has unpacked yet
/// ```
///
/// A file in `files` never changes, and nothing points to one that isn't there. So changing one of the small files above
/// changes everything at once, and being cut off anywhere leaves either the old state or the new one.
struct LibraryStore: Sendable {
    enum Pointer: String { case edition, next, before, fetching }

    /// The map of a region that is on the phone.
    struct Map: Codable, Hashable {
        var basemap, terrain: AppFile
        /// Nil also for a map from before there were height lines.
        var contours: AppFile?

        var files: [AppFile] { [basemap, terrain] + [contours].compactMap(\.self) }
        var bytes: Int { files.reduce(0) { $0 + $1.bytes } }
    }

    /// A map the hiker asked for.
    struct Download: Codable, Hashable {
        var isPaused = false
        /// The hiker has said "Use cellular now" for this map: how often the switch had been turned on then. See
        /// `CellularRule`. Earlier versions kept a copy of the switch instead, under another name.
        var cellularSaidAt: Int?
        /// The map is here, and only the height lines are to come. Nil is no: it wasn't always there.
        var onlyContours: Bool?
    }

    let root: URL
    let keys: [SigningKey]
    var disk = Disk()
    /// How much of a file one request asks for, bytes. Pieces from before it was changed are of no use after.
    var pieceSize = 8 << 20
    /// What comes with the app: where each file is, by its hash.
    private let bundled: [String: URL]
    let bundledIndex: AppIndex?
    /// The watch draws its own map, so it doesn't have the coarse one. And it has little memory.
    let isOnWatch: Bool
    /// On the watch: what has stopped the app is left aside. The iPhone gets its trails while the app is open, so there
    /// nothing comes again by itself.
    var notes: StepNotes?

    private var files: URL { root.appending(path: "files", directoryHint: .isDirectory) }
    var parts: URL { root.appending(path: "parts", directoryHint: .isDirectory) }
    private var parcelsFolder: URL { root.appending(path: "parcels", directoryHint: .isDirectory) }
    private var maps: URL { root.appending(path: "maps.json") }
    private var downloads: URL { root.appending(path: "downloads.json") }
    private var forWatch: URL { root.appending(path: "watch.json") }
    private func url(of pointer: Pointer) -> URL { root.appending(path: "\(pointer.rawValue).json") }

    /// - Parameters:
    ///   - bundle: The folder in the app with an edition, without the maps of the regions.
    init(root: URL, bundle: URL?, keys: [SigningKey], isOnWatch: Bool = false) {
        (self.root, self.keys, self.isOnWatch) = (root, keys, isOnWatch)
        let index = bundle.flatMap { try? Data(contentsOf: $0.appending(path: AppIndex.name)) }
            .flatMap { try? AppIndex(signed: $0, keys: keys) }
        bundledIndex = index
        bundled = Dictionary(
            (index?.stateFiles ?? []).compactMap { file in bundle.map { (file.sha256, $0.appending(path: file.name)) }
            },
            uniquingKeysWith: { first, _ in first })
    }

    func prepare() throws {
        for folder in [root, files, parts] { try disk.makeFolder(folder) }
        try disk.excludeFromBackups(root)
    }

    // MARK: Whole files

    private func place(of file: AppFile) -> URL {
        // MapLibre and people looking for a mistake like to see what kind of file it is.
        let kind = file.name.split(separator: ".").last.map(String.init) ?? "data"
        return files.appending(path: "\(file.sha256).\(kind)")
    }

    /// Where a file is, in the app or among what was downloaded. Nil when it isn't here, or not all of it.
    func url(of file: AppFile) -> URL? {
        [bundled[file.sha256], place(of: file)].compactMap(\.self).first { disk.size(of: $0) == file.bytes }
    }

    /// What is in a file, unpacked, after checking that it is what the index says.
    func read(_ file: AppFile) throws(LibraryProblem) -> Data {
        disk.willRead(file.name)
        guard let url = url(of: file), let data = try? Data(contentsOf: url), data.isFile(file),
            let contents = try? file.name.hasSuffix(".gz") ? Gzip.decompress(data, limit: 1 << 28) : data
        else { throw .damaged(file.name) }
        return contents
    }

    /// Whether it is here and still what the index says. It reads the file, so not for maps.
    func isIntact(_ file: AppFile) -> Bool {
        url(of: file).flatMap { try? Data(contentsOf: $0, options: .mappedIfSafe) }?.isFile(file) == true
    }

    /// What this device needs of an edition: everything but the maps of the regions.
    func files(of index: AppIndex) -> [AppFile] { isOnWatch ? index.trailFiles : index.stateFiles }

    /// All of that is here.
    func isWhole(_ index: AppIndex) -> Bool { files(of: index).allSatisfy { url(of: $0) != nil } }

    /// The hashes of what is here of an edition, and of the one in the app. And of what else has come in parcels: each was
    /// checked before it got its name.
    func held(of index: AppIndex) -> Set<String> {
        let known = files(of: index) + (bundledIndex.map(files) ?? [])
        let others = disk.contents(of: files).filter { $0.pathExtension != "new" }
            .map { String($0.lastPathComponent.prefix { $0 != "." }) }
        return Set(known.filter { url(of: $0) != nil }.map(\.sha256))
            .union(Set(others).subtracting(known.map(\.sha256)))
    }

    /// Removes files that aren't what they were any more, so that they are fetched again. Not the maps: reading 200 MB
    /// takes too long whenever the app opens. Throws when one of them can't be removed, as it would be taken for a good one,
    /// and when the task is cancelled, which says nothing about a file.
    func removeDamaged(of index: AppIndex) throws {
        var problem: (any Error)?
        for file in files(of: index) where disk.size(of: place(of: file)) != nil {
            let hash = try? disk.sha256(of: place(of: file))
            try Task.checkCancellation()
            if hash != file.sha256 { do { try removeFile(file) } catch { problem = error } }
        }
        if let problem { throw problem }
    }

    func removeFile(_ file: AppFile) throws { try disk.remove(place(of: file)) }

    /// Takes in a file that has come whole and was checked.
    func add(_ file: AppFile, from url: URL) throws { try disk.rename(url, to: place(of: file)) }

    /// The same, but leaves `url` where it is.
    func addCopy(_ file: AppFile, of url: URL) throws {
        if self.url(of: file) == nil { try disk.copy(url, to: place(of: file)) }
    }

    /// The files of which there is no own copy.
    func notCopied(of index: AppIndex) -> [AppFile] {
        files(of: index).filter { disk.size(of: place(of: $0)) != $0.bytes }
    }

    /// Keeps an own copy of what only the app has. The next version of the app comes with other files.
    func keepCopies(of index: AppIndex) throws {
        for file in notCopied(of: index) {
            guard let url = bundled[file.sha256] else { throw LibraryProblem.damaged(file.name) }
            try disk.copy(url, to: place(of: file))
        }
    }

    // MARK: What is in use

    func index(_ pointer: Pointer) -> AppIndex? {
        (try? Data(contentsOf: url(of: pointer))).flatMap { try? AppIndex(signed: $0, keys: keys) }
    }

    /// The same, but never one that has stopped the app: that goes, as the iPhone can send it again. Reading it is a step.
    /// - Parameter needsTwo: A hike is under way on it.
    func tried(_ pointer: Pointer, needsTwo: Bool = false) -> AppIndex? {
        guard let notes, disk.size(of: url(of: pointer)) != nil else { return index(pointer) }
        let file = StepNotes.Thing.file(.parcel, url(of: pointer))
        var found: AppIndex?
        if !notes.isAside(file) {
            let step = notes.begin(.open, [file], needsTwo: needsTwo)
            found = index(pointer)
            step.end()
            // Such as on a locked watch.
            if found == nil { return nil }
        }
        if let found, found.edition == bundledIndex?.edition || !notes.isAside(.edition(found.edition)) { return found }
        try? remove(pointer)
        return nil
    }

    /// The note for using an edition. None for the one in the app: without that there would be nothing left to open.
    /// - Parameter needsTwo: A hike is under way on it.
    func begin(_ place: StepNotes.Place, _ edition: Int, needsTwo: Bool = false) -> StepNotes.Step? {
        edition == bundledIndex?.edition ? nil : notes?.begin(place, [.edition(edition)], needsTwo: needsTwo)
    }

    func set(_ pointer: Pointer, to index: AppIndex) throws { try disk.write(index.signed, to: url(of: pointer)) }

    func remove(_ pointer: Pointer) throws { try disk.remove(url(of: pointer)) }

    /// The one step in which a new edition takes the place of the old.
    func useNext() throws { try disk.rename(url(of: .next), to: url(of: .edition)) }

    func readMaps() -> [Region.ID: Map] { read(maps) }
    func save(_ maps: [Region.ID: Map]) throws { try disk.write(JSONEncoder().encode(maps), to: self.maps) }
    func readDownloads() -> [Region.ID: Download] { read(downloads) }
    func save(_ downloads: [Region.ID: Download]) throws {
        try disk.write(JSONEncoder().encode(downloads), to: self.downloads)
    }

    /// The map that is being fetched for the watch.
    func readForWatch() -> AppFile? {
        (try? Data(contentsOf: forWatch)).flatMap { try? JSONDecoder().decode(AppFile.self, from: $0) }
            .flatMap { $0.isSafe ? $0 : nil }
    }
    func saveForWatch(_ file: AppFile?) throws {
        guard let file else { return try disk.remove(forWatch) }
        try disk.write(JSONEncoder().encode(file), to: forWatch)
    }

    /// A whole file goes to somebody else, and isn't here any more.
    func hand(_ file: AppFile, to url: URL) throws { try disk.take(place(of: file), to: url) }

    private func read<Value: Decodable>(_ url: URL) -> [String: Value] {
        (try? JSONDecoder().decode([String: Value].self, from: Data(contentsOf: url))) ?? [:]
    }

    // MARK: Parcels

    /// What the phone has sent, the last to come first.
    func parcels() -> [URL] {
        disk.contents(of: parcelsFolder).sorted { $0.lastPathComponent > $1.lastPathComponent }
    }

    /// What is known of a parcel here before it is opened.
    func things(of parcel: URL) -> [StepNotes.Thing] {
        [.file(.parcel, parcel)] + [Int(parcel.pathExtension)].compactMap(\.self).map { .edition($0) }
    }

    /// Takes a parcel from where the system has put it, where it doesn't stay.
    /// - Parameter edition: What is in it, as the phone says. Nil from an older app there.
    func keep(parcel: URL, of edition: Int?) throws {
        let thing = edition.map(StepNotes.Thing.edition) ?? .file(.parcel, parcel)
        // The system hands it over each time the app opens, until this has returned once.
        if notes?.isAside(thing) == true { throw LibraryProblem.damaged("parcel") }
        let step = notes?.begin(.keepTrails, [thing])
        defer { step?.end() }
        try disk.makeFolder(root)
        try disk.excludeFromBackups(root)
        try disk.makeFolder(parcelsFolder)
        // Not an `Int`: many watches have 32-bit ones, and there the app would stop here, each time it opens.
        // The number is in it, so that it is known what it is before anyone opens it.
        let name =
            "\(Int64(Date.now.timeIntervalSince1970 * 1000))-\(UUID().uuidString)"
            + (edition.map { ".\($0)" } ?? "")
        let place = parcelsFolder.appending(path: name)
        try disk.take(parcel, to: place)
    }

    /// Puts what is in a parcel with the other files. Each is checked against `index`, which was in the parcel too.
    func unpack(_ parcel: EditionParcel, of index: AppIndex) throws {
        let wanted = Dictionary(files(of: index).map { ($0.sha256, $0) }) { first, _ in first }
        for hash in parcel.files {
            // A hike has begun.
            try Task.checkCancellation()
            // Nothing says how large one is that the index doesn't know.
            guard let file = wanted[hash] else { throw LibraryProblem.damaged(hash) }
            guard url(of: file) == nil else {
                try parcel.skip(file.bytes)
                continue
            }
            let part = parts.appending(path: hash)
            try disk.write(file.bytes, from: parcel.contents, to: part)
            guard disk.size(of: part) == file.bytes, try disk.sha256(of: part) == hash else {
                throw LibraryProblem.damaged(file.name)
            }
            try add(file, from: part)
        }
    }

    // MARK: Cleaning up

    /// Removes whole files that none of `used` is. The ones in the app are not touched.
    func removeFiles(except used: some Sequence<AppFile>) throws {
        let kept = Set(used.map { place(of: $0).lastPathComponent })
        for url in disk.contents(of: files) where !kept.contains(url.lastPathComponent) { try disk.remove(url) }
    }

    /// Removes what has come of files that nobody waits for any more, and what a crash left behind.
    func removeParts(except fetches: some Sequence<FileFetch>) throws {
        let kept = Set(fetches.map(\.key))
        for url in disk.contents(of: parts) where !kept.contains(FileFetch.key(of: url)) { try disk.remove(url) }
        for url in disk.contents(of: root) where url.pathExtension == "new" { try disk.remove(url) }
    }
}

extension Data {
    fileprivate func isFile(_ file: AppFile) -> Bool {
        count == file.bytes && SHA256.hash(data: self).hex == file.sha256
    }
}
