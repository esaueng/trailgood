import Foundation

/// What a watch says about the trails it has, so that the phone sends only what is new.
public struct EditionWord: Sendable, Hashable {
    /// The newest edition of which it has everything.
    public var edition: Int
    /// The hashes of the files it has. A name stands for what is in a file, so this is all the phone has to know.
    public var files: Set<String>

    init(edition: Int, files: Set<String>) { (self.edition, self.files) = (edition, files) }

    /// For WatchConnectivity.
    public var message: [String: Any] { ["edition": edition, "files": files.sorted()] }

    public init?(_ message: [String: Any]) {
        guard let edition = message["edition"] as? Int, let files = message["files"] as? [String] else { return nil }
        self.init(edition: edition, files: Set(files))
    }
}

/// An edition on its way from the phone to the watch, in one file: its signed index, and those of its files that the watch
/// doesn't have. One file, as the watch can use all of it or nothing.
///
/// ```
/// {"index":12772,"files":["bd4e…"]}    a line that says what comes
/// …                                    the index
/// …                                    each file, as large as the index says
/// ```
///
/// Nothing in it is trusted before the index is. It is read piece by piece, as an app on a watch gets little memory.
struct EditionParcel {
    private struct Head: Codable {
        var index: Int
        var files: [String]
    }

    /// As it was signed.
    let index: Data
    /// The hashes of the files in it, in order.
    let files: [String]
    /// From here on they follow.
    let contents: FileHandle

    /// Far more than the hashes of all files need, bytes.
    private static let largestHead = 1 << 16

    init(_ url: URL) throws {
        contents = try FileHandle(forReadingFrom: url)
        do {
            let begin = try contents.read(upToCount: Self.largestHead) ?? Data()
            guard let end = begin.firstIndex(of: UInt8(ascii: "\n")),
                let head = try? JSONDecoder().decode(Head.self, from: begin[..<end]),
                (1...AppIndex.largest).contains(head.index)
            else { throw LibraryProblem.damaged("parcel") }
            try contents.seek(toOffset: UInt64(end + 1))
            index = try contents.read(upToCount: head.index) ?? Data()
            files = head.files
        } catch {
            try? contents.close()
            throw error
        }
    }

    func skip(_ bytes: Int) throws { try contents.seek(toOffset: contents.offset() + UInt64(bytes)) }

    func close() { try? contents.close() }

    /// - Parameter files: The hashes of those to put in. All are files of the edition.
    static func write(_ edition: Edition, with files: Set<String>, to url: URL) throws {
        let files = edition.index.trailFiles.filter { files.contains($0.sha256) }
        var head = try JSONEncoder().encode(Head(index: edition.index.signed.count, files: files.map(\.sha256)))
        head.append(UInt8(ascii: "\n"))
        try (head + edition.index.signed).write(to: url)
        let target = try FileHandle(forWritingTo: url)
        defer { try? target.close() }
        try target.seekToEnd()
        for file in files {
            guard let source = edition.store.url(of: file) else { throw LibraryProblem.damaged(file.name) }
            // None is large, and a phone has room for it.
            try target.write(contentsOf: Data(contentsOf: source, options: .mappedIfSafe))
        }
    }
}
