import Foundation
import Observation
import TrailKit
import WatchConnectivity

/// Sends finished hikes to the iPhone, whenever that is near again, and deletes each one here once the iPhone has said
/// that it is saved there.
@MainActor @Observable
final class HikeSender: NSObject {
    /// How many hikes are still only on the watch.
    private(set) var waiting = 0

    private let store: HikeStore
    private let folder = URL.applicationSupportDirectory.appending(path: "Outbox", directoryHint: .isDirectory)
    private static let sentKey = "sentAt"
    /// When each hike was last sent.
    private var sentAt: [UUID: Double] {
        get {
            let saved = UserDefaults.standard.dictionary(forKey: Self.sentKey) as? [String: Double] ?? [:]
            return Dictionary(
                uniqueKeysWithValues: saved.compactMap { key, at in UUID(uuidString: key).map { ($0, at) } })
        }
        set {
            UserDefaults.standard.set(
                Dictionary(uniqueKeysWithValues: newValue.map { ($0.uuidString, $1) }), forKey: Self.sentKey)
        }
    }
    /// A hike that is still being saved in Health waits, so that the iPhone learns of the workout with it.
    private var held: Set<UUID> = []
    /// Nor is any sent before it is clear whether the app was cut off while doing that.
    private var isReady = false

    init(store: HikeStore) {
        self.store = store
        super.init()
    }

    func activate() {
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    /// Hikes can be sent from now on.
    func start() {
        guard !isReady else { return }
        isReady = true
        activate()
        send()
    }

    func hold(_ recording: HikeRecording) { held.insert(recording.id) }

    func release(_ recording: HikeRecording) {
        held.remove(recording.id)
        send()
    }

    /// Sends what waits. Also after a while when no answer came, as either can get lost.
    func send() {
        let kept = store.all().filter { $0.endedAt != nil }
        waiting = kept.count
        guard isReady, WCSession.isSupported(), WCSession.default.activationState == .activated else { return }
        let transfers = WCSession.default.outstandingFileTransfers
        let onTheWay = transfers.compactMap { HikeLink.id(HikeLink.hike, in: $0.file.metadata) }
        let ready = kept.filter { !held.contains($0.id) }
        let plan = HikeOutbox.plan(
            kept: Set(ready.map(\.id)), onTheWay: Set(onTheWay), sentAt: sentAt, now: Date.now.timeIntervalSince1970)
        for transfer in transfers {
            if let id = HikeLink.id(HikeLink.hike, in: transfer.file.metadata), plan.cancel.contains(id) {
                transfer.cancel()
            }
        }
        for recording in ready where plan.send.contains(recording.id) {
            guard let file = try? parcel(of: recording) else { continue }
            WCSession.default.transferFile(file, metadata: [HikeLink.hike: recording.id.uuidString])
            sentAt[recording.id] = Date.now.timeIntervalSince1970
        }
    }

    /// Each time a new file, as an earlier one may still be on its way.
    private func parcel(of recording: HikeRecording) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appending(path: "\(recording.id.uuidString)-\(UUID().uuidString)")
        try store.parcel(of: recording).write(to: file)
        return file
    }

    private func isSaved(_ id: UUID) {
        sentAt[id] = nil
        // Never one that is still going on.
        if let recording = store.all().first(where: { $0.id == id && $0.endedAt != nil }) {
            try? store.delete(recording)
        }
        waiting = store.all().count { $0.endedAt != nil }
    }

    private func hasFailed(_ id: UUID) { sentAt[id] = nil }

    /// The iPhone's answer can wake the app. It stays awake until that is dealt with.
    func takeAnswers() async {
        activate()
        for _ in 0..<20 where WCSession.default.activationState != .activated || WCSession.default.hasContentPending {
            try? await Task.sleep(for: .milliseconds(500))
        }
    }
}

extension HikeSender: WCSessionDelegate {
    nonisolated func session(
        _ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: (any Error)?
    ) {
        Task { @MainActor in send() }
    }

    nonisolated func session(_ session: WCSession, didReceiveUserInfo info: [String: Any]) {
        guard let id = HikeLink.id(HikeLink.saved, in: info) else { return }
        Task { @MainActor in isSaved(id) }
    }

    nonisolated func session(_ session: WCSession, didFinish transfer: WCSessionFileTransfer, error: (any Error)?) {
        try? FileManager.default.removeItem(at: transfer.file.fileURL)
        guard error != nil, let id = HikeLink.id(HikeLink.hike, in: transfer.file.metadata) else { return }
        Task { @MainActor in hasFailed(id) }
    }
}
