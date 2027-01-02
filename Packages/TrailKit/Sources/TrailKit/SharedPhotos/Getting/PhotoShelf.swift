import CryptoKit
import Foundation
import Synchronization

/// The photos of other hikers on this iPhone: the list, the pictures of the regions whose maps are here, and which of them the hiker
/// doesn't want to see any more. Not in backups.
public struct PhotoShelf: Sendable {
    /// Of each region there are this many pictures, the newest ones.
    public static let most = 200

    /// What was reported and hasn't left yet.
    struct Report: Codable, Hashable {
        var id: ListedPhoto.ID
        var reason: String
    }
    /// What the hiker has done. It stays when the photos are turned off.
    private struct Mine: Codable {
        var hidden: [ListedPhoto.ID] = []
        var reports: [Report] = []
    }

    /// Looking at the file and changing it is one step.
    private static let changes = Mutex(())
    private let folder: URL
    private let most: Int
    var disk = Disk()
    var space = FreeSpace()
    private var list: URL { folder.appending(path: "list.json") }
    private var mine: URL { folder.appending(path: "mine.json") }
    private var pictures: URL { folder.appending(path: "Pictures", directoryHint: .isDirectory) }

    public init(folder: URL, most: Int = PhotoShelf.most) { (self.folder, self.most) = (folder, most) }

    // MARK: The list

    /// Whether it is time to ask for a new one. Also when the clock was wrong.
    func isOld(at now: Date = .now) -> Bool {
        let values = try? list.resourceValues(forKeys: [.contentModificationDateKey])
        guard let date = values?.contentModificationDate else { return true }
        return !(0..<RouteShelf.day).contains(now.timeIntervalSince(date))
    }

    /// In place of the old one, which stays when this isn't a list, or an older one.
    func take(_ data: Data, at now: Date = .now) throws {
        _ = try PhotoList.read(data, at: now)
        if let have = try? Data(contentsOf: list), RouteList.isNewer(have, than: data, at: now) {
            // It has been asked for today all the same.
            try? FileManager.default.setAttributes([.modificationDate: now], ofItemAtPath: list.path)
            return
        }
        try makeFolder(folder)
        try disk.write(data, to: list)
    }

    /// Those whose pictures belong on this iPhone, in the order of the list. It reads all of the list, so off the main thread.
    ///
    /// - Parameter region: Where a trail is. Nil for one that isn't in the trails on this iPhone.
    func wanted(in regions: Set<Region.ID>, region: (Hike.ID) -> Region.ID?) throws -> [ListedPhoto] {
        guard !regions.isEmpty, disk.size(of: list) != nil else { return [] }
        // Nobody may see again what they have hidden, so without that file there are none.
        let hidden = Set(try Self.changes.withLock { _ in try read().hidden })
        // A damaged one is as good as none. One that can't be read now says nothing about the pictures.
        guard let all = try? PhotoList.read(try Data(contentsOf: list)) else { return [] }
        var counts: [Region.ID: Int] = [:]
        return all.filter { photo in
            guard let region = region(photo.trail), regions.contains(region), counts[region, default: 0] < most else {
                return false
            }
            // A hidden one counts too. Else the service would see from the one that is fetched in its place that something was hidden.
            counts[region, default: 0] += 1
            return !hidden.contains(photo.id)
        }
    }

    // MARK: The pictures

    /// Its name has what is in it too, so that another picture under the same ID never passes for this one.
    public func file(of photo: ListedPhoto) -> URL {
        pictures.appending(path: "\(photo.id)-\(photo.sha256.prefix(16)).jpg")
    }

    /// Those of them whose picture is here.
    func here(_ photos: [ListedPhoto]) -> [ListedPhoto] {
        let names = Set(disk.contents(of: pictures).map(\.lastPathComponent))
        return photos.filter { names.contains(file(of: $0).lastPathComponent) }
    }

    /// Deletes every other picture.
    func keep(only photos: [ListedPhoto]) {
        let names = Set(photos.map { file(of: $0).lastPathComponent })
        for file in disk.contents(of: pictures) where !names.contains(file.lastPathComponent) { try? disk.remove(file) }
    }

    /// Whether there is room for one more, and a hike can still be saved after that.
    func hasRoom(for photo: ListedPhoto) -> Bool {
        (try? space.check(for: photo.bytes, keeping: FreeSpace.kept, at: folder)) != nil
    }

    #if !os(watchOS)
        /// Throws when it isn't the picture that the list has. Nothing is written then.
        func put(_ data: Data, as photo: ListedPhoto) throws {
            guard photo.isPicture(data) else { throw CocoaError(.fileReadCorruptFile) }
            try makeFolder(folder)
            try makeFolder(pictures)
            try Self.changes.withLock { _ in
                // It can have been hidden while it was on its way.
                guard try !read().hidden.contains(photo.id) else { return }
                try disk.writeQuickly(data, to: file(of: photo))
            }
        }
    #endif

    /// What all of it takes, bytes.
    func bytes() -> Int { ([list] + disk.contents(of: pictures)).reduce(0) { $0 + (disk.size(of: $1) ?? 0) } }

    /// The hiker wants none of them. What they have hidden stays hidden if they ever turn them on again.
    func empty() {
        try? disk.remove(pictures)
        try? disk.remove(list)
    }

    // MARK: What the hiker does

    /// For good, on this iPhone only. Its picture is gone with that.
    public func hide(_ id: ListedPhoto.ID) throws { try hide(id, nil) }

    /// The same, and the service is told once there is a connection.
    public func report(_ id: ListedPhoto.ID, for reason: String) throws { try hide(id, Report(id: id, reason: reason)) }

    private func hide(_ id: ListedPhoto.ID, _ report: Report?) throws {
        try change { mine in
            if !mine.hidden.contains(id) { mine.hidden.append(id) }
            if let report, !mine.reports.contains(report) { mine.reports.append(report) }
        }
        for file in disk.contents(of: pictures) where file.lastPathComponent.hasPrefix(id) { try? disk.remove(file) }
    }

    var reports: [Report] { get throws { try Self.changes.withLock { _ in try read().reports } } }
    func hasLeft(_ report: Report) throws { try change { $0.reports.removeAll { $0 == report } } }
    func isHidden(_ id: ListedPhoto.ID) throws -> Bool {
        try Self.changes.withLock { _ in try read().hidden.contains(id) }
    }

    private func change(_ change: (inout Mine) -> Void) throws {
        try makeFolder(folder)
        try Self.changes.withLock { _ in
            var now = try read()
            change(&now)
            try disk.write(JSONEncoder().encode(now), to: mine)
        }
    }

    /// Throws when it is there and can't be read.
    private func read() throws -> Mine {
        let data: Data
        do { data = try Data(contentsOf: mine) } catch CocoaError.fileReadNoSuchFile { return Mine() }
        return (try? JSONDecoder().decode(Mine.self, from: data)) ?? Mine()
    }

    private func makeFolder(_ url: URL) throws {
        try disk.makeFolder(url)
        // Only the outer one, as all that is in it goes with it.
        if url == folder { try disk.excludeFromBackups(folder) }
    }
}

#if !os(watchOS)
    import ImageIO
    import UniformTypeIdentifiers

    extension ListedPhoto {
        /// Whether this is its picture: as long as the list says, with its SHA-256, and one JPEG of its size. It isn't decoded for that.
        func isPicture(_ data: Data) -> Bool {
            guard data.count == bytes, SHA256.hash(data: data).hex == sha256 else { return false }
            let options = [kCGImageSourceShouldCache: false] as CFDictionary
            guard let source = CGImageSourceCreateWithData(data as CFData, options),
                CGImageSourceGetType(source) as String? == UTType.jpeg.identifier, CGImageSourceGetCount(source) == 1,
                let facts = CGImageSourceCopyPropertiesAtIndex(source, 0, options) as? [CFString: Any]
            else { return false }
            return facts[kCGImagePropertyPixelWidth] as? Int == width
                && facts[kCGImagePropertyPixelHeight] as? Int == height
        }
    }
#endif
