import Foundation

/// What `OwnListSender` needs of the system, so that a test can stand in for it.
@MainActor
public protocol OwnListEnd {
    /// The same place as `WatchEnd.folder`.
    var folder: URL? { get }
    /// What the watch has said last about its list. Nil before its app was ever opened, and from one that knows no list.
    var ownWord: OwnWord? { get }
    /// The same as `WatchEnd.aside`.
    var aside: AsideWord { get }
    /// The system keeps it until the watch has got it, and goes on without the app.
    /// - Parameter state: Which list it is.
    func send(ownList: URL, state: String)
    /// Takes back every list that hasn't arrived yet, and nothing else.
    func takeBackOwnLists()
}

/// Hands the hiker's routes and favorites to the watch, whenever they are others than those the watch has.
///
/// As with the trails, what the watch says counts in the end.
@MainActor
public final class OwnListSender {
    /// What was sent last.
    struct Sent: Codable, Equatable {
        var word: OwnWord
        var file: HikeOutbox.Sent
        /// What the watch had said before.
        var heard: OwnWord?
        /// The system has it. Without that the app was cut off before.
        var isHandedOver = false
        /// It has stopped the app on the watch. Nil is no, as in what was noted before there was this.
        var isAside: Bool?
    }

    private static let sentFile = "own.json"
    private static let kind = "own"

    private let link: any OwnListEnd
    private let now: () -> Date
    private let read: @Sendable () throws -> OwnList
    /// As it is on this iPhone. Nil until it could be read.
    private var parcel: OwnParcel?
    /// Counts the changes: one that comes while the list is read makes that reading worthless.
    private var changes = 0

    /// - Parameter read: Gets the list from the disk, not on the main thread.
    public init(
        link: any OwnListEnd, now: @escaping () -> Date = { .now }, read: @escaping @Sendable () throws -> OwnList
    ) { (self.link, self.now, self.read) = (link, now, read) }

    /// To be called when a route or a star has changed, and when the app opens.
    public func listHasChanged() async {
        changes += 1
        parcel = nil
        await look()
    }

    /// Sends what is due. To be called whenever the watch may have said something, or can be reached again.
    public func look() async {
        if parcel == nil {
            let before = changes
            // Such as on a locked phone. The next look tries again.
            guard let new = try? await Self.pack(read) else { return }
            // The one who made the change looks too.
            guard before == changes else { return }
            parcel = new
        }
        send()
    }

    @concurrent
    private static func pack(_ read: @Sendable () throws -> OwnList) async throws -> OwnParcel { try OwnParcel(read()) }

    /// Whether the watch has the list as it is here. Nil when nobody knows: it has said nothing yet, or this couldn't be read.
    public var isThere: Bool? {
        guard link.folder != nil, let word = link.ownWord, let parcel else { return nil }
        return word.state == parcel.word.state
    }

    private func isDue(_ state: String, after sent: Sent?, isOnTheWay: Bool, at time: Double) -> Bool {
        let word = link.ownWord
        guard word?.state != state else { return false }
        guard let sent, sent.word.state == state else { return word != nil || state != (sent?.word.state ?? "") }
        // A clock that was set back must not hold it up.
        let isOver = abs(time - sent.file.at) >= (sent.file.hasFailed ? sent.file.wait(isNear: false) : 86_400)
        if sent.file.hasFailed || isOnTheWay { return isOver }
        // It has arrived. An app that knows no list says nothing about it, however often it comes. After an update it does.
        return word != sent.heard || word != nil && isOver
    }

    private func send() {
        guard var parcel, let folder = link.folder else { return }
        var sent = readSent(in: folder)
        if sent?.isHandedOver == false { sent = nil }
        if link.aside.own.contains(parcel.word.state) {
            takeBackFiles(in: folder)
            if var sent, sent.word.state == parcel.word.state, sent.isAside != true {
                sent.isAside = true
                _ = save(sent, in: folder)
            }
            return
        }
        // Another build of the app is on the watch, and tries it again.
        if sent?.isAside == true { sent = nil }
        let time = now().timeIntervalSince1970
        // The file is here for as long as the system has it.
        let isOnTheWay = sent.map { FileManager.default.fileExists(atPath: folder.appending(path: $0.file.file).path) }
        guard isDue(parcel.word.state, after: sent, isOnTheWay: isOnTheWay ?? false, at: time) else {
            // The watch has it. Another one can still be on its way, such as after a star that was given and taken again.
            if sent != nil, link.ownWord?.state == parcel.word.state { takeBack(in: folder) }
            return
        }
        takeBack(in: folder)
        // By the clock, unless that was set back.
        parcel.word.number = max(
            Int64(time * 1000), (link.ownWord?.number ?? 0) + 1, (sent?.word.number ?? 0) + 1)
        let file = folder.appending(path: "\(UUID().uuidString).\(Self.kind)")
        let before = sent?.word.state == parcel.word.state ? sent?.file : nil
        var new = Sent(
            word: parcel.word, file: HikeOutbox.Sent(file.lastPathComponent, at: time, after: before),
            heard: link.ownWord)
        // Where this can't be noted, nothing is sent: it would be sent again and again.
        guard save(new, in: folder) else { return }
        do { try parcel.write(to: file) } catch {
            // Such as on a full phone. The next look tries again.
            try? FileManager.default.removeItem(at: file)
            return
        }
        link.send(ownList: file, state: parcel.word.state)
        new.isHandedOver = true
        _ = save(new, in: folder)
    }

    /// The system is done with a list.
    public func isDone(with file: URL, hasFailed: Bool) async {
        try? FileManager.default.removeItem(at: file)
        guard hasFailed, let folder = link.folder, var sent = readSent(in: folder) else { return }
        sent.file.fail(file.lastPathComponent, at: now().timeIntervalSince1970)
        _ = save(sent, in: folder)
        // The first time right away, as the system then waits for the watch by itself.
        await look()
    }

    private func takeBack(in folder: URL) {
        takeBackFiles(in: folder)
        try? FileManager.default.removeItem(at: folder.appending(path: Self.sentFile))
    }

    private func takeBackFiles(in folder: URL) {
        link.takeBackOwnLists()
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        for file in files where file.pathExtension == Self.kind { try? FileManager.default.removeItem(at: file) }
    }

    private func readSent(in folder: URL) -> Sent? {
        (try? Data(contentsOf: folder.appending(path: Self.sentFile)))
            .flatMap { try? JSONDecoder().decode(Sent.self, from: $0) }
    }

    private func save(_ sent: Sent, in folder: URL) -> Bool {
        guard let data = try? JSONEncoder().encode(sent) else { return false }
        return (try? data.write(to: folder.appending(path: Self.sentFile), options: .atomic)) != nil
    }
}
