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
    /// Says which trails are on the watch. Only the last word counts, and the iPhone can read it again later.
    /// - Returns: Whether the system has taken it.
    func say(_ word: EditionWord) -> Bool
    /// Wakes the app in the background, not before `time`. Only the last one counts.
    func wake(at time: Date)
}

/// The way to the iPhone, for a hike that is on both. What is sent opens the app there in the background, also from a pocket.
@MainActor
final class PhoneWire: HikeWire {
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

    func say(_ word: EditionWord) -> Bool { (try? session.updateApplicationContext(word.message)) != nil }

    func wake(at time: Date) {
        // As a string it is the name of the task for `backgroundTask(.appRefresh)`.
        WKApplication.shared().scheduleBackgroundRefresh(
            withPreferredDate: time, userInfo: HikeSender.refresh as NSString
        ) { @Sendable _ in }
    }

    private static func hike(of transfer: WCSessionFileTransfer) -> UUID? {
        HikeLink.id(HikeLink.hike, in: transfer.file.metadata)
    }
}
