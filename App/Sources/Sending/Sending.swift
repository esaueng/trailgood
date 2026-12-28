import Foundation
import Observation
import TrailKit

/// Sends finished hikes to TrailGood to help the map, and takes them back. A hike goes only after a tap on "Send", without
/// anything that says whose it is or when it was (`HikeCut`). What has to wait for a connection is tried again when the app is
/// opened, and never during a hike.
@MainActor @Observable
final class Sending {
    /// How much the hiker leaves out at both ends. Kept, as whoever once wanted more of it wants it the next time too.
    static let reach = Setting<HikeCut.Reach>("leftOutAtBothEnds") { .quarterMile }

    private(set) var states: [HikeRecording.ID: SentHikes.State] = [:]
    /// Why something still waits.
    private(set) var problem: HikeBoxProblem?
    /// How many rounds there are now.
    private var rounds = 0
    var isBusy: Bool { rounds > 0 }
    /// Nothing says anything about it until the service is there.
    let isOffered: Bool
    /// Not during a hike, and not before the app knows whether there is one.
    @ObservationIgnored var mayConnect: @MainActor () -> Bool = { false }

    private let hikes: HikeStore
    private let sent: SentHikes
    private let sender: HikeSender

    init(_ hikes: HikeStore) {
        self.hikes = hikes
        var folder = URL.applicationSupportDirectory.appending(path: "Sent", directoryHint: .isDirectory)
        var box: any HikeBox = WebHikeBox()
        var isOffered = SentHikes.isLive
        #if DEBUG
            if let test = TestBox() { (folder, box, isOffered) = (test.sent, test, true) }
        #endif
        sent = SentHikes(folder: folder)
        sender = HikeSender(hikes: hikes, sent: sent, box: box)
        self.isOffered = isOffered
        states = sent.states
    }

    /// Whoever has sent a hike can always take it back.
    func isOffered(for hike: HikeRecording) -> Bool { isOffered || states[hike.id] != nil }

    /// What was sent of a hike, or is to be.
    func line(of hike: HikeRecording) -> HikeLine? { sent.line(of: hike.id) }

    /// What of a hike would go, and what stays here. Nil when it can't be read. It reads the whole recording, so off the main
    /// thread.
    func cut(of hike: HikeRecording, leavingOut reach: HikeCut.Reach) async -> HikeCut? {
        try? await Self.cut(of: hike, leavingOut: reach, from: hikes, sent)
    }

    @concurrent
    private static func cut(
        of hike: HikeRecording, leavingOut reach: HikeCut.Reach, from hikes: HikeStore, _ sent: SentHikes
    ) async throws -> HikeCut {
        try hikes.cut(of: hike, leavingOut: reach, used: sent.circles, secret: sent.secret())
    }

    /// The hiker has tapped "Send".
    func send(_ cut: HikeCut, of hike: HikeRecording) throws {
        try sent.send(cut, of: hike.id)
        run()
    }

    func takeBack(_ hike: HikeRecording) throws {
        try sent.takeBack(hike.id)
        run()
    }

    /// The hike was deleted here, so its copy goes too. If this fails, the next round notices that it is gone.
    func forget(_ hike: HikeRecording.ID) {
        try? sent.forget(hike)
        run()
    }

    /// Tries what waits. Without anything that waits, it connects to nothing.
    func run() {
        states = sent.states
        guard mayConnect() else { return }
        rounds += 1
        Task {
            problem = await sender.run { @MainActor [mayConnect] in mayConnect() }
            rounds -= 1
            states = sent.states
        }
    }
}

extension HikeCut.Reach: Codable {}

#if DEBUG
    /// A folder in place of the service, for UI tests. A file named `offline` in it means that there is no connection, and
    /// one named `full` that the service is there but takes nothing now.
    struct TestBox: HikeBox {
        private let folder: URL
        /// Where the app notes what was sent.
        let sent: URL

        /// Nil when the test brings none along.
        init?() {
            guard let path = ProcessInfo.processInfo.environment["HIKES_TO"] else { return nil }
            folder = URL(filePath: path, directoryHint: .isDirectory)
            sent = folder.deletingLastPathComponent().appending(path: "Sent", directoryHint: .isDirectory)
        }

        private func isThere(_ name: String) -> Bool {
            FileManager.default.fileExists(atPath: folder.appending(path: name).path)
        }

        private func connect() throws(HikeBoxProblem) {
            if isThere("offline") { throw .noConnection }
            if isThere("full") { throw .notNow }
        }

        func put(_ body: Data, as name: String) async throws(HikeBoxProblem) {
            try connect()
            do { try body.write(to: folder.appending(path: "\(name).json")) } catch { throw .notNow }
        }

        func remove(_ name: String, key: Data) async throws(HikeBoxProblem) {
            try connect()
            try? FileManager.default.removeItem(at: folder.appending(path: "\(name).json"))
        }
    }
#endif
