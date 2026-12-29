import Foundation

/// What `EditionSender` needs of the system, so that a test can stand in for it.
@MainActor
public protocol WatchEnd {
    /// A place for what is only about the watch that is paired now, which goes when TrailGood goes from it. Nil without a
    /// watch that has the app.
    var folder: URL? { get }
    /// What the watch has said last. Nil before its app was ever opened.
    var word: EditionWord? { get }
    /// What has stopped the app there. Empty from an older one.
    var aside: AsideWord { get }
    /// The system keeps it until the watch has got it, and goes on without the app.
    func send(_ parcel: URL, of edition: Int)
    /// Takes back every parcel that hasn't arrived yet.
    func takeBack()
}

/// Hands the newest trails and closures to the watch: only what that doesn't have, and once for each edition.
///
/// The watch says what it has, and that is what counts in the end. Whatever gets lost on the way is sent again when the
/// watch still hasn't said that it has it, but not over and over: a watch can be off, full, or in the middle of a hike.
@MainActor
public final class EditionSender {
    /// What was sent last.
    struct Sent: Codable, Equatable {
        var edition: Int
        /// The hashes of what was in it.
        var files: Set<String>
        var file: HikeOutbox.Sent
        /// The system has it. Without that the app was cut off while it wrote the parcel.
        var isHandedOver = false
        /// It has stopped the app on the watch. Nil is no, as in what was noted before there was this.
        var isAside: Bool?

        /// How long to wait for the watch before sending the same again, s. It can take that long until it is on a wrist.
        static let patience = 86_400.0

        var wait: Double { file.hasFailed ? file.wait(isNear: false) : Self.patience }
    }

    private static let sentFile = "sent.json"
    private static let kind = "parcel"

    private let link: any WatchEnd
    private let now: () -> Date
    private var edition: Edition?
    /// The parcel that is just being written.
    private var writing: String?

    public init(link: any WatchEnd, now: @escaping () -> Date = { .now }) { (self.link, self.now) = (link, now) }

    /// `edition` is the one the phone uses now.
    public func offer(_ edition: Edition) async {
        // Two can come at almost the same time, in either order.
        guard edition.number >= self.edition?.number ?? 0 else { return }
        self.edition = edition
        await look()
    }

    /// The hashes of what the watch needs of an edition now. Nil when there is nothing to send.
    static func due(
        _ edition: Int, _ files: Set<String>, for word: EditionWord, after sent: Sent?, now: Double
    ) -> Set<String>? {
        guard word.edition < edition else { return nil }
        let missing = files.subtracting(word.files)
        // One that would do is on its way, or has just arrived. A clock that was set back must not hold it up.
        if let sent, sent.edition == edition, missing.isSubset(of: sent.files), abs(now - sent.file.at) < sent.wait {
            return nil
        }
        return missing
    }

    /// Sends what is due. To be called whenever the watch may have said something, or can be reached again.
    public func look() async {
        guard let edition, let folder = link.folder, let word = link.word else { return }
        var sent = readSent(in: folder)
        if let last = sent, !last.isHandedOver, last.file.file != writing { sent = nil }
        if link.aside.editions.contains(edition.number) {
            link.takeBack()
            removeParcels(in: folder)
            if var sent, sent.edition == edition.number, sent.isAside != true {
                sent.isAside = true
                _ = save(sent, in: folder)
            }
            return
        }
        // Another build of the app is on the watch, and tries it again.
        if sent?.isAside == true { sent = nil }
        // An edition that is newer here than there makes an older one on its way useless.
        if let sent, word.edition >= sent.edition || edition.number > sent.edition { link.takeBack() }
        let files = Set(edition.index.trailFiles.map(\.sha256))
        let time = now().timeIntervalSince1970
        guard let missing = Self.due(edition.number, files, for: word, after: sent, now: time) else {
            if word.edition >= edition.number { removeParcels(in: folder) }
            return
        }
        link.takeBack()
        removeParcels(in: folder)
        let parcel = folder.appending(path: "\(UUID().uuidString).\(Self.kind)")
        let before = sent?.edition == edition.number ? sent?.file : nil
        var new = Sent(
            edition: edition.number, files: missing,
            file: HikeOutbox.Sent(parcel.lastPathComponent, at: time, after: before))
        // Where this can't be noted, nothing is sent: it would be sent again and again.
        guard save(new, in: folder) else { return }
        writing = parcel.lastPathComponent
        defer { if writing == parcel.lastPathComponent { writing = nil } }
        do {
            try await Self.write(edition, with: missing, to: parcel)
        } catch {
            // Such as on a full phone.
            try? FileManager.default.removeItem(at: parcel)
            return fail(parcel.lastPathComponent)
        }
        // Another can have taken its place meanwhile, or another watch.
        guard link.folder == folder, readSent(in: folder) == new else {
            try? FileManager.default.removeItem(at: parcel)
            return
        }
        link.send(parcel, of: edition.number)
        new.isHandedOver = true
        _ = save(new, in: folder)
    }

    /// The system is done with a parcel.
    public func isDone(with parcel: URL, hasFailed: Bool) async {
        try? FileManager.default.removeItem(at: parcel)
        guard hasFailed else { return }
        fail(parcel.lastPathComponent)
        // The first time right away, as the system then waits for the watch by itself.
        await look()
    }

    private func fail(_ file: String) {
        guard let folder = link.folder, var sent = readSent(in: folder) else { return }
        sent.file.fail(file, at: now().timeIntervalSince1970)
        _ = save(sent, in: folder)
    }

    private func readSent(in folder: URL) -> Sent? {
        (try? Data(contentsOf: folder.appending(path: Self.sentFile)))
            .flatMap { try? JSONDecoder().decode(Sent.self, from: $0) }
    }

    private func save(_ sent: Sent, in folder: URL) -> Bool {
        guard let data = try? JSONEncoder().encode(sent) else { return false }
        return (try? data.write(to: folder.appending(path: Self.sentFile), options: .atomic)) != nil
    }

    private func removeParcels(in folder: URL) {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        for file in files where file.pathExtension == Self.kind { try? FileManager.default.removeItem(at: file) }
    }

    /// It can be some megabytes, so off the main thread.
    @concurrent
    private static func write(_ edition: Edition, with files: Set<String>, to url: URL) async throws {
        try EditionParcel.write(edition, with: files, to: url)
    }
}
