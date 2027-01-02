import Foundation
import WatchConnectivity

@testable import TrailGoodWatch

/// A watch without an iPhone. The simulator of a watch can be paired with one that still has a hike from another test, and hands it over
/// in the middle of this one. So every test that isn't about the iPhone opens the app with this.
@MainActor
final class NoPhone: PhoneLink, HikeWire {
    let (isActive, isNear, isReady, isReachable) = (false, false, false, false)
    let onTheWay: Set<UUID> = []

    func send(_ file: URL, of hike: UUID) {}
    func takeBack(_ hike: UUID) {}
    func tell(_ message: [String: String]) {}
    func say(_ word: WatchWord) -> Bool { false }
    func send(_ word: Data) {}
    func wake() {}
    func wake(at time: Date) {}
}

extension PhoneLink {
    /// Nothing comes from an iPhone by itself in a test, whichever stand-in it has.
    func open(for ear: any WCSessionDelegate) {}
}
