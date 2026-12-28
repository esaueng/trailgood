import Foundation
import TrailKit
import WatchConnectivity

/// Takes in the hikes that the watch has finished, and tells it once they are saved here. Apart from the workout of a hike
/// in Apple Health and how fast the hiker usually is, nothing else goes either way.
final class WatchLink: NSObject, WCSessionDelegate {
    private let store: HikeStore
    private let onHike: @MainActor () -> Void
    /// Sent once that is possible. From here and from the system's own thread, and the watch must not end up with an older
    /// one, such as after "Forget".
    private let pace = LastWord<PersonalPace> { pace in
        guard WCSession.isSupported(), WCSession.default.activationState == .activated else { return }
        // Fails without a watch or its app, and then nobody waits for it.
        try? WCSession.default.updateApplicationContext(HikeLink.context(pace))
    }

    init(store: HikeStore, onHike: @escaping @MainActor () -> Void) {
        (self.store, self.onHike) = (store, onHike)
    }

    func activate() {
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    /// The watch can't learn it by itself, as its hikes don't stay there.
    func send(_ pace: PersonalPace) { self.pace.set(pace) }

    /// The file is gone when this returns, so the hike is saved right here.
    func session(_ session: WCSession, didReceive file: WCSessionFile) {
        // Without an answer the watch keeps the hike and sends it again.
        guard let parcel = try? HikeParcel(contentsOf: file.fileURL), (try? store.receive(parcel)) != nil else {
            return
        }
        var answer = [HikeLink.saved: parcel.recording.id.uuidString]
        answer[HikeLink.workout] = parcel.recording.healthWorkout?.uuidString
        session.transferUserInfo(answer)
        Task { [onHike] in await onHike() }
    }

    /// The hike is here already, and its workout took longer.
    func session(_ session: WCSession, didReceiveUserInfo info: [String: Any]) {
        guard let hike = HikeLink.id(HikeLink.hike, in: info), let workout = HikeLink.id(HikeLink.workout, in: info)
        else { return }
        _ = try? store.note(workoutOfWatch: workout, of: hike)
        Task { [onHike] in await onHike() }
    }

    func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: (any Error)?) {
        pace.again()
    }

    /// The app can be new on the watch.
    func sessionWatchStateDidChange(_ session: WCSession) { pace.again() }

    func sessionDidBecomeInactive(_ session: WCSession) {}

    /// Another watch is paired now.
    func sessionDidDeactivate(_ session: WCSession) { session.activate() }
}
