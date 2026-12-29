import Foundation
import TrailKit
import WatchConnectivity

/// Takes in the hikes that the watch has finished, and tells it once they are saved here. Hands it the newest trails and
/// closures, as it can't get them itself. Apart from the workout of a hike in Apple Health, how fast the hiker
/// usually is, the units they read, the warnings they want, what trails the watch has, and a hike under way (`HikeCompanion`),
/// nothing else goes either way.
final class WatchLink: NSObject, WCSessionDelegate, @unchecked Sendable {
    private let store: HikeStore
    private let onHike: @MainActor () -> Void
    /// The hike goes on here, and this is how it ended on the watch.
    var onParcel: (@MainActor (HikeParcel) async -> Void)?
    /// Something about the hike under way.
    var onWord: (@MainActor (Data) async -> Void)?
    var onReach: (@MainActor () -> Void)?
    /// Decides when the watch gets which files.
    private let trails: EditionSender
    /// Sent once that is possible. From here and from the system's own thread, and the watch must not end up with an older
    /// one, such as after "Forget".
    private let word = LastWord<HikeLink.Word> { word in
        guard WCSession.isSupported(), WCSession.default.activationState == .activated else { return }
        // Fails without a watch or its app, and then nobody waits for it.
        try? WCSession.default.updateApplicationContext(word.context)
    }

    @MainActor init(store: HikeStore, onHike: @escaping @MainActor () -> Void) {
        (self.store, self.onHike) = (store, onHike)
        trails = EditionSender(link: PairedWatch())
    }

    /// `edition` is in use on this iPhone now.
    @MainActor func offer(_ edition: Edition) { Task { await trails.offer(edition) } }

    /// The watch may need something, or can be reached again.
    private func look() { Task { [trails] in await trails.look() } }

    func activate() {
        guard WCSession.isSupported() else { return }
        // It reads the same numbers as here, also when they are only as this iPhone has them.
        let word = word
        @Sendable func send(_ units: UnitChoice) { word.change(from: .init()) { $0.units = units } }
        Units.choice.onChange(send)
        send(Units.choice.value)
        @Sendable func sendWarnings(_ choices: WarningChoices) { word.change(from: .init()) { $0.warnings = choices } }
        WarningChoices.choice.onChange(sendWarnings)
        sendWarnings(WarningChoices.choice.value)
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    /// The watch can't learn it by itself, as its hikes don't stay there.
    func send(_ pace: PersonalPace) { word.change(from: .init()) { $0.pace = pace } }

    /// The file is gone when this returns, so the hike is saved right here.
    func session(_ session: WCSession, didReceive file: WCSessionFile) {
        // Without an answer the watch keeps the hike and sends it again.
        guard let parcel = try? HikeParcel(contentsOf: file.fileURL), let isDone = try? store.receive(parcel) else {
            return
        }
        guard isDone else {
            Task { [onParcel] in await onParcel?(parcel) }
            return
        }
        answer(parcel)
        Task { [onHike] in await onHike() }
    }

    /// The hike is over here too, or isn't open any more, so the file that came before that can be taken now.
    func settle(_ hike: HikeRecording.ID) {
        guard let parcel = store.waitingParcel(of: hike), (try? store.receive(parcel, isOpen: false)) == true else {
            return
        }
        answer(parcel)
        Task { [onHike] in await onHike() }
    }

    private func answer(_ parcel: HikeParcel) {
        var answer = [HikeLink.saved: parcel.recording.id.uuidString]
        answer[HikeLink.workout] = parcel.recording.healthWorkout?.uuidString
        answer[HikeLink.ended] = parcel.recording.endedAt.map { "\($0)" }
        WCSession.default.transferUserInfo(answer)
    }

    func session(_ session: WCSession, didReceiveMessageData word: Data) {
        Task { [onWord] in await onWord?(word) }
    }

    /// The hike is here already, and its workout took longer.
    func session(_ session: WCSession, didReceiveUserInfo info: [String: Any]) {
        guard let hike = HikeLink.id(HikeLink.hike, in: info), let workout = HikeLink.id(HikeLink.workout, in: info)
        else { return }
        _ = try? store.note(workoutOfWatch: workout, of: hike)
        Task { [onHike] in await onHike() }
    }

    func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: (any Error)?) {
        look()
        word.again()
        Task { [onReach] in await onReach?() }
    }
    func session(_ session: WCSession, didReceiveApplicationContext context: [String: Any]) { look() }
    func sessionReachabilityDidChange(_ session: WCSession) {
        if session.isReachable { look() }
        Task { [onReach] in await onReach?() }
    }
    /// The app can be new on the watch.
    func sessionWatchStateDidChange(_ session: WCSession) {
        look()
        word.again()
    }

    func session(_ session: WCSession, didFinish transfer: WCSessionFileTransfer, error: (any Error)?) {
        let (file, hasFailed) = (transfer.file.fileURL, error != nil)
        Task { [trails] in await trails.isDone(with: file, hasFailed: hasFailed) }
    }

    func sessionDidBecomeInactive(_ session: WCSession) {}

    /// Another watch is paired now.
    func sessionDidDeactivate(_ session: WCSession) { session.activate() }
}

/// The watch that is paired now, if it has the app.
private struct PairedWatch: WatchEnd {
    private var session: WCSession { .default }

    var folder: URL? {
        guard WCSession.isSupported(), session.activationState == .activated, session.isPaired,
            session.isWatchAppInstalled
        else { return nil }
        return session.watchDirectoryURL
    }
    var word: EditionWord? { EditionWord(session.receivedApplicationContext) }

    func send(_ parcel: URL) { session.transferFile(parcel, metadata: [HikeLink.edition: true]) }

    func takeBack() { for transfer in session.outstandingFileTransfers { transfer.cancel() } }
}
