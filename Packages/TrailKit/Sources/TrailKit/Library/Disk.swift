import CryptoKit
import Foundation

/// Every change the library makes to the disk. All go through `willChange`, so a test can cut the power between any two.
///
/// What a file name stands for is either the old file or the new one, whole: a file is written next to its place, is on
/// the disk for good, and is then renamed.
struct Disk: Sendable {
    /// Throws to stop the change that comes next.
    var willChange: @Sendable () throws -> Void = {}
    /// The same for all but removing, which a full disk still allows. It doesn't allow renaming.
    var willWrite: @Sendable () throws -> Void = {}
    /// Before a whole file is read and unpacked, by its name.
    var willRead: @Sendable (String) -> Void = { _ in }

    private var files: FileManager { .default }

    func makeFolder(_ url: URL) throws {
        guard !files.fileExists(atPath: url.path) else { return }
        try willChange()
        try willWrite()
        try files.createDirectory(at: url, withIntermediateDirectories: true)
    }

    /// iOS downloads the files again, so a backup would only make the hiker's larger.
    func excludeFromBackups(_ url: URL) throws {
        var (url, values) = (url, URLResourceValues())
        guard try url.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup != true else { return }
        try willChange()
        try willWrite()
        values.isExcludedFromBackup = true
        try url.setResourceValues(values)
    }

    func write(_ data: Data, to url: URL) throws {
        let next = url.appendingPathExtension("new")
        try willChange()
        try willWrite()
        try data.write(to: next)
        try secure(next)
        try rename(next, to: url)
    }

    /// The same without waiting until it is on the disk for good: an app that is stopped has written it, a watch without power
    /// may not have.
    func writeQuickly(_ data: Data, to url: URL) throws {
        try willChange()
        try willWrite()
        try data.write(to: url, options: .atomic)
    }

    /// In place of what is there.
    func rename(_ from: URL, to: URL) throws {
        try willChange()
        try willWrite()
        guard Darwin.rename(from.path, to.path) == 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
    }

    /// The same for a file that somebody else has written: all of it is on the disk for good before it gets its name.
    func renameForGood(_ from: URL, to: URL) throws {
        try secure(from)
        try rename(from, to: to)
    }

    /// Takes a file from where the system or another part of the app has put it. Nobody says that this is on the same disk.
    func take(_ from: URL, to: URL) throws {
        do { try rename(from, to: to) } catch {
            try copy(from, to: to)
            try? remove(from)
        }
    }

    /// Each takes the place of the other, in one step. Folders too.
    func swap(_ one: URL, _ other: URL) throws {
        try willChange()
        try willWrite()
        guard renamex_np(one.path, other.path, UInt32(RENAME_SWAP)) == 0 else {
            throw POSIXError(.init(rawValue: errno) ?? .EIO)
        }
    }

    func copy(_ from: URL, to: URL) throws {
        // A hike can begin while an update copies the same file.
        let next = to.appendingPathExtension("\(UUID()).new")
        do {
            try willChange()
            try willWrite()
            // Takes no room and no time where the disk can share what is in both.
            try files.copyItem(at: from, to: next)
            try secure(next)
            try rename(next, to: to)
        } catch {
            try? remove(next)
            throw error
        }
    }

    func remove(_ url: URL) throws {
        guard files.fileExists(atPath: url.path) else { return }
        try willChange()
        try files.removeItem(at: url)
    }

    /// Forgets what is in it.
    func empty(_ url: URL) throws {
        try willChange()
        try Data().write(to: url)
    }

    /// Writes `piece` into `whole` from `offset` on, and forgets what was there behind that.
    func append(_ piece: URL, to whole: URL, at offset: Int) throws {
        try willChange()
        try willWrite()
        if !files.fileExists(atPath: whole.path) { try Data().write(to: whole) }
        let (source, target) = (try FileHandle(forReadingFrom: piece), try FileHandle(forWritingTo: whole))
        defer {
            try? source.close()
            try? target.close()
        }
        try target.truncate(atOffset: UInt64(offset))
        try target.seek(toOffset: UInt64(offset))
        while let part = try source.read(upToCount: Self.block), !part.isEmpty { try target.write(contentsOf: part) }
        try target.synchronize()
    }

    /// Writes the next `bytes` of `source` to a new file, or as many as there are.
    func write(_ bytes: Int, from source: FileHandle, to url: URL) throws {
        try willChange()
        try willWrite()
        try Data().write(to: url)
        let target = try FileHandle(forWritingTo: url)
        defer { try? target.close() }
        var left = bytes
        while left > 0,
            try autoreleasepool(invoking: {
                guard let part = try source.read(upToCount: min(left, Self.block)), !part.isEmpty else { return false }
                try target.write(contentsOf: part)
                left -= part.count
                return true
            })
        {}
        try target.synchronize()
    }

    private func secure(_ url: URL) throws {
        // A folder can't be opened for writing. Its files were secured when they were written, and here only share their room.
        var info = stat()
        if stat(url.path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR { return try secureFolder(url) }
        let file = try FileHandle(forWritingTo: url)
        defer { try? file.close() }
        try file.synchronize()
    }

    private func secureFolder(_ url: URL) throws {
        let folder = open(url.path, O_RDONLY)
        guard folder >= 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
        defer { close(folder) }
        guard fsync(folder) == 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
    }

    // MARK: Reading

    private static let block = 1 << 20

    /// Nil when there is no file.
    func size(of url: URL) -> Int? {
        var info = stat()
        return stat(url.path, &info) == 0 ? Int(info.st_size) : nil
    }

    /// Nil when there is no such folder. Throws when it is there and can't be read, which is not the same as an empty one.
    func list(_ folder: URL) throws -> [URL]? {
        do {
            return try files.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return nil
        }
    }

    func contents(of folder: URL) -> [URL] {
        (try? files.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
    }

    /// Without having more than a small part of it in memory.
    func sha256(of url: URL) throws -> String {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        var hash = SHA256()
        while try autoreleasepool(invoking: {
            guard let part = try file.read(upToCount: Self.block), !part.isEmpty else { return false }
            hash.update(data: part)
            return true
        }) { try Task.checkCancellation() }
        return hash.finalize().hex
    }
}

/// How much room there is on the phone, or on the watch.
struct FreeSpace: Sendable {
    /// Stays free when a map is downloaded, bytes: a hike has to be saved, whatever else happens.
    static let kept = 200_000_000
    /// The same for trails and closures. They are small, and a closure matters more than a map.
    static let keptForTrails = 20_000_000
    /// Stays free on a watch when it takes the map of a region, bytes. Music, photos and the next watchOS want room too, and
    /// the map is there without it, only not from close up.
    static let keptOnWatch = 1_000_000_000

    /// Nil when nobody knows.
    var bytes: @Sendable (URL) -> Int? = { url in
        #if os(watchOS)
            // `volumeAvailableCapacity` is an `Int`, and many watches have 32-bit ones: with more than 2 GB free that would
            // be any number.
            let values = try? url.resourceValues(forKeys: [.volumeAvailableCapacityKey]).allValues
            return (values?[.volumeAvailableCapacityKey] as? NSNumber).map { Int(clamping: $0.int64Value) }
        #else
            let values = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
            return values?.volumeAvailableCapacityForImportantUsage.map(Int.init)
        #endif
    }

    func check(for needed: Int, keeping kept: Int, at url: URL) throws(LibraryProblem) {
        guard needed > 0, let free = bytes(url) else { return }
        // What is missing, as that is what the hiker has to free.
        if free < needed + kept { throw .noSpace(needed + kept - free) }
    }
}

extension Sequence<UInt8> {
    var hex: String { map { String(format: "%02x", $0) }.joined() }
}

extension Data {
    /// Nil when it isn't one.
    init?(hex: String) {
        let digits = hex.compactMap(\.hexDigitValue)
        guard digits.count == hex.count, digits.count.isMultiple(of: 2) else { return nil }
        self = Data(stride(from: 0, to: digits.count, by: 2).map { UInt8(digits[$0] * 16 + digits[$0 + 1]) })
    }
}
