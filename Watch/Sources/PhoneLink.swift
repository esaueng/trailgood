import Foundation
import TrailKit
import WatchConnectivity
import WatchKit

/// What `HikeSender` needs of the system, so that a test can stand in for it.
@MainActor
protocol PhoneLink {
    var isActive: Bool { get }
    /// The iPhone can be reached now.
    var isNear: Bool { get }
    /// The hikes whose file the system still holds.
    var onTheWay: Set<UUID> { get }
    func send(_ file: URL, of hike: UUID)
    /// Takes back every file of a hike that isn't sent yet.
    func takeBack(_ hike: UUID)
    /// The system keeps it until the iPhone has got it.
    func tell(_ message: [String: String])
    /// Says which trails are on the watch, and which of the hiker's routes and favorites. Only the last word counts, and the
    /// iPhone can read it again later.
    /// - Returns: Whether the system has taken it.
    func say(_ word: WatchWord) -> Bool
    /// Wakes the app in the background, not before `time`. Only the last one counts.
    func wake(at time: Date)
    /// From now on `ear` gets whatever comes from the iPhone.
    func open(for ear: any WCSessionDelegate)
}

/// What the watch has, for the iPhone to know what to send.
struct WatchWord: Equatable {
    var trails: EditionWord
    /// Nil when nobody can say now, such as on a locked watch.
    var own: OwnWord?
    /// What the watch has left aside, as it has stopped the app.
    var aside = AsideWord([])
    /// The hike screen that was picked last, on either device. Nil when nobody ever has.
    var screen: HikeScreenPick?
    /// The maps from close up. Nil only in tests of something else.
    var maps: MapWord?

    /// All of it each time, as one replaces the last. An older iPhone app only reads what it knows.
    var context: [String: Any] {
        var context = trails.message
        context[HikeLink.own] = own?.message
        context.merge(HikeLink.Word(screen: screen).context) { $1 }
        if !aside.isEmpty { context[HikeLink.aside] = aside.message }
        context[HikeLink.maps] = maps?.message
        return context
    }
}

/// The way to the iPhone, for a hike that is on both. What is sent opens the app there in the background, also from a pocket.
@MainActor
final class PhoneWire: HikeWire {
    var isReady: Bool { !WCSession.isSupported() || WCSession.default.activationState == .activated }
    var isReachable: Bool {
        WCSession.isSupported() && WCSession.default.activationState == .activated && WCSession.default.isReachable
    }

    /// An older iPhone app takes no notice. The system says on a queue of its own that a word was lost, and
    /// `HikePair` sees that by itself.
    func send(_ word: Data) {
        WCSession.default.sendMessageData(word, replyHandler: nil) { @Sendable _ in }
    }

    func wake() {}
}

struct SystemLink: PhoneLink {
    private var session: WCSession { .default }

    var isActive: Bool { WCSession.isSupported() && session.activationState == .activated }
    var isNear: Bool { session.isReachable }
    var onTheWay: Set<UUID> { Set(session.outstandingFileTransfers.compactMap(Self.hike)) }

    func send(_ file: URL, of hike: UUID) { session.transferFile(file, metadata: [HikeLink.hike: hike.uuidString]) }

    func takeBack(_ hike: UUID) {
        for transfer in session.outstandingFileTransfers where Self.hike(of: transfer) == hike {
            transfer.cancel()
            try? FileManager.default.removeItem(at: transfer.file.fileURL)
        }
    }

    func tell(_ message: [String: String]) { session.transferUserInfo(message) }

    func say(_ word: WatchWord) -> Bool { (try? session.updateApplicationContext(word.context)) != nil }

    func wake(at time: Date) {
        // As a string it is the name of the task for `backgroundTask(.appRefresh)`.
        WKApplication.shared().scheduleBackgroundRefresh(
            withPreferredDate: time, userInfo: HikeSender.refresh as NSString
        ) { @Sendable _ in }
    }

    func open(for ear: any WCSessionDelegate) {
        guard WCSession.isSupported() else { return }
        session.delegate = ear
        session.activate()
    }

    private static func hike(of transfer: WCSessionFileTransfer) -> UUID? {
        HikeLink.id(HikeLink.hike, in: transfer.file.metadata)
    }
}
