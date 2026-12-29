import Foundation
import TrailKit
import WatchConnectivity

/// What the way to the watch needs of the system, so that a test can stand in for it.
@MainActor
protocol WatchFiles {
    /// Goes when TrailGood goes from the watch. Nil without a watch that has the app.
    var folder: URL? { get }
    /// What the watch app has said last.
    var context: [String: Any] { get }
    func send(_ file: URL, as kind: ToWatch.Kind)
    /// Takes back what is still on its way of one kind.
    func takeBack(_ kind: ToWatch.Kind)
}

/// All that goes to the watch in files: newer trails and closures, and the hiker's own routes and favorites. Each has its own
/// rules for when it goes.
@MainActor
final class ToWatch {
    /// The name in what comes with a file. A watch app that doesn't know it takes no notice.
    enum Kind: String, CaseIterable {
        case edition, own

        init?(_ metadata: [String: Any]?) {
            guard let kind = Self.allCases.first(where: { metadata?[$0.rawValue] != nil }) else { return nil }
            self = kind
        }

        var metadata: [String: Any] { [rawValue: true] }
    }

    private let trails: EditionSender
    private let own: OwnListSender

    /// - Parameter list: Reads the routes and favorites from the disk, not on the main thread.
    init(files: any WatchFiles = SystemFiles(), list: @escaping @Sendable () throws -> OwnList) {
        let watch = PairedWatch(files: files)
        (trails, own) = (EditionSender(link: watch), OwnListSender(link: watch, read: list))
    }

    /// `edition` is in use on this iPhone now.
    func offer(_ edition: Edition) async { await trails.offer(edition) }

    /// A route or a star has changed.
    func ownListHasChanged() async { await own.listHasChanged() }

    /// Whether the watch has the routes and favorites as they are here. Nil when it hasn't said so.
    var hasOwnList: Bool? { own.isThere }

    /// The watch may need something, or can be reached again.
    func look() async {
        // The small one first: nobody has to wait for new closures with a new route.
        await own.look()
        await trails.look()
    }

    /// The system is done with a file.
    func isDone(with file: URL, _ kind: Kind?, hasFailed: Bool) async {
        switch kind {
        case .own: await own.isDone(with: file, hasFailed: hasFailed)
        case .edition: await trails.isDone(with: file, hasFailed: hasFailed)
        case nil: break
        }
    }
}

/// The watch that is paired now, if it has the app.
private struct PairedWatch: WatchEnd, OwnListEnd {
    let files: any WatchFiles

    var folder: URL? { files.folder }
    var word: EditionWord? { EditionWord(files.context) }
    var ownWord: OwnWord? { (files.context[HikeLink.own] as? [String: Any]).flatMap(OwnWord.init) }

    func send(_ parcel: URL) { files.send(parcel, as: .edition) }
    func takeBack() { files.takeBack(.edition) }
    func send(ownList: URL) { files.send(ownList, as: .own) }
    func takeBackOwnLists() { files.takeBack(.own) }
}

struct SystemFiles: WatchFiles {
    private var session: WCSession { .default }

    var folder: URL? {
        guard WCSession.isSupported(), session.activationState == .activated, session.isPaired,
            session.isWatchAppInstalled
        else { return nil }
        return session.watchDirectoryURL
    }
    var context: [String: Any] { session.receivedApplicationContext }

    func send(_ file: URL, as kind: ToWatch.Kind) { session.transferFile(file, metadata: kind.metadata) }

    func takeBack(_ kind: ToWatch.Kind) {
        for transfer in session.outstandingFileTransfers where ToWatch.Kind(transfer.file.metadata) == kind {
            transfer.cancel()
        }
    }
}
