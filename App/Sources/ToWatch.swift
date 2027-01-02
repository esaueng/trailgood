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
    /// - Parameter id: Says what is in it, before anyone opens it.
    func send(_ file: URL, as kind: ToWatch.Kind, id: String)
    /// Takes back what is still on its way of one kind.
    /// - Parameter id: Only this one. Nil for all.
    func takeBack(_ kind: ToWatch.Kind, id: String?)
    /// Whether one of a kind is still on its way.
    /// - Parameter id: Only this one. Nil for any.
    func isSending(_ kind: ToWatch.Kind, id: String?) -> Bool
}

/// All that goes to the watch in files: newer trails and closures, the hiker's own routes and favorites, and after all of those the maps
/// from close up. Each has its own rules for when it goes.
@MainActor
final class ToWatch {
    /// The name in what comes with a file. A watch app that doesn't know it takes no notice.
    enum Kind: String, CaseIterable {
        case edition, own, map

        init?(_ metadata: [String: Any]?) {
            guard let kind = Self.allCases.first(where: { metadata?[$0.rawValue] != nil }) else { return nil }
            self = kind
        }

        /// An older watch app only looks for the name. An older iPhone app sent no text with it.
        func metadata(_ id: String) -> [String: Any] { [rawValue: id] }

        /// Whether it is one of this kind, and this very one.
        func fits(_ metadata: [String: Any]?, id: String?) -> Bool {
            Self(metadata) == self && (id == nil || metadata?[rawValue] as? String == id)
        }
    }

    private let trails: EditionSender
    private let own: OwnListSender
    /// The maps from close up. Its state is in the settings.
    let maps: MapSender

    /// What the maps go by, as it is now: why they have to wait, and the regions whose own map is on this iPhone.
    struct ForMaps: Equatable {
        var pause: MapSender.Pause?
        var here: Set<Region.ID> = []
    }
    var forMaps: () -> ForMaps = { ForMaps() }
    private let wish: Setting<Bool>

    /// - Parameters:
    ///   - source: Where the maps come from.
    ///   - list: Reads the routes and favorites from the disk, not on the main thread.
    init(
        files: any WatchFiles, maps source: any MapSource, wantsMaps: Setting<Bool> = ToWatch.wantsMaps,
        list: @escaping @Sendable () throws -> OwnList
    ) {
        let watch = PairedWatch(files: files)
        (trails, own) = (EditionSender(link: watch), OwnListSender(link: watch, read: list))
        let info = Bundle.main.infoDictionary ?? [:]
        let app = ["CFBundleShortVersionString", "CFBundleVersion"].map { info[$0] as? String ?? "" }
        maps = MapSender(link: watch, source: source, isOn: wantsMaps.value, app: app.joined(separator: "-"))
        wish = wantsMaps
    }

    /// `edition` is in use on this iPhone now.
    func offer(_ edition: Edition) async {
        await trails.offer(edition)
        renewForMaps()
        maps.offer(edition)
    }

    /// A route or a star has changed.
    func ownListHasChanged() async {
        await own.listHasChanged()
        lookAtMaps()
    }

    // MARK: Maps

    /// Whether the hiker wants the maps from close up on the watch.
    nonisolated static let wantsMaps = Setting<Bool>("watchMaps") { true }

    /// Turned off, they go from the watch too, once it hears of it.
    func set(wantsMaps: Bool) {
        (wish.value, maps.isOn) = (wantsMaps, wantsMaps)
        lookAtMaps()
    }

    /// A hike has begun or ended, or something else has changed that the maps go by.
    func lookAtMaps() {
        renewForMaps()
        maps.look()
    }

    private func renewForMaps() {
        let now = forMaps()
        if maps.pause != now.pause { maps.pause = now.pause }
        maps.here = now.here
    }

    // MARK: What the watch says

    /// Whether the watch has the routes and favorites as they are here. Nil when it hasn't said so.
    var hasOwnList: Bool? { own.isThere }

    /// The watch may need something, or can be reached again.
    func look() async {
        // The small one first: nobody has to wait for new closures with a new route.
        await own.look()
        await trails.look()
        // Last, as they wait for both.
        lookAtMaps()
    }

    /// The system is done with a file.
    func isDone(with file: URL, _ kind: Kind?, hasFailed: Bool) async {
        switch kind {
        case .own: await own.isDone(with: file, hasFailed: hasFailed)
        case .edition: await trails.isDone(with: file, hasFailed: hasFailed)
        case .map: maps.isDone(with: file, hasFailed: hasFailed)
        case nil: return
        }
        // Now it can be their turn.
        lookAtMaps()
    }
}

/// The watch that is paired now, if it has the app.
private struct PairedWatch: WatchEnd, OwnListEnd, MapEnd {
    let files: any WatchFiles

    var folder: URL? { files.folder }
    var word: EditionWord? { EditionWord(files.context) }
    var ownWord: OwnWord? { (files.context[HikeLink.own] as? [String: Any]).flatMap(OwnWord.init) }
    var mapWord: MapWord? { MapWord(message: files.context[HikeLink.maps] as? [String: Any]) }
    var aside: AsideWord { AsideWord(message: files.context[HikeLink.aside] as? [String: Any]) }

    func send(_ parcel: URL, of edition: Int) { files.send(parcel, as: .edition, id: "\(edition)") }
    func takeBack() { files.takeBack(.edition, id: nil) }
    func send(ownList: URL, state: String) { files.send(ownList, as: .own, id: state) }
    func takeBackOwnLists() { files.takeBack(.own, id: nil) }

    var hasOthers: Bool { files.isSending(.edition, id: nil) || files.isSending(.own, id: nil) }
    func send(map: URL, hash: String) { files.send(map, as: .map, id: hash) }
    func isSending(map hash: String) -> Bool { files.isSending(.map, id: hash) }
    func takeBack(map hash: String) { files.takeBack(.map, id: hash) }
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

    func send(_ file: URL, as kind: ToWatch.Kind, id: String) {
        session.transferFile(file, metadata: kind.metadata(id))
    }

    func takeBack(_ kind: ToWatch.Kind, id: String?) {
        for transfer in session.outstandingFileTransfers where kind.fits(transfer.file.metadata, id: id) {
            transfer.cancel()
        }
    }

    func isSending(_ kind: ToWatch.Kind, id: String?) -> Bool {
        session.outstandingFileTransfers.contains { kind.fits($0.file.metadata, id: id) }
    }
}
