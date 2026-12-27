import Foundation
import TrailKit
import WatchConnectivity

/// Takes in the hikes that the watch has finished, and tells it once they are saved here. Apart from the workout of a hike
/// in Apple Health, nothing else goes either way.
final class WatchLink: NSObject, WCSessionDelegate {
    private let store: HikeStore
    private let onHike: @MainActor () -> Void

    init(store: HikeStore, onHike: @escaping @MainActor () -> Void) {
        (self.store, self.onHike) = (store, onHike)
    }

    func activate() {
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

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
    }
    func sessionDidBecomeInactive(_ session: WCSession) {}

    /// Another watch is paired now.
    func sessionDidDeactivate(_ session: WCSession) { session.activate() }
}
