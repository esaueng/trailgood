import Foundation
import Observation
import TrailKit

/// Sends finished hikes to TrailGood to help the map, and takes them back. A hike goes only after a tap on "Send", without
/// anything that says whose it is or when it was (`HikeCut`). What has to wait is tried again while the app is open and when it
/// is opened, and never during a hike.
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
    /// Only then it tries again by itself.
    @ObservationIgnored var isInFront = false { didSet { if !isInFront { next?.cancel() } } }
    /// The next try, while something waits.
    @ObservationIgnored private var next: Task<Void, Never>?
    /// The service takes 20 requests a minute from one address. Whoever deletes more hikes than that at once needs several rounds.
    private let pause: Duration

    private let hikes: HikeStore
    private let sent: SentHikes
    private let sender: HikeSender

    convenience init(_ hikes: HikeStore) {
        var folder = URL.applicationSupportDirectory.appending(path: "Sent", directoryHint: .isDirectory)
        var box: any HikeBox = WebHikeBox()
        var isOffered = SentHikes.isLive
        var pause = Duration.seconds(70)
        #if DEBUG
            if let test = TestBox() { (folder, box, isOffered, pause) = (test.sent, test, true, test.pause ?? pause) }
        #endif
        self.init(hikes, sent: SentHikes(folder: folder), box: box, isOffered: isOffered, pause: pause)
    }

    init(_ hikes: HikeStore, sent: SentHikes, box: any HikeBox, isOffered: Bool, pause: Duration) {
        (self.hikes, self.sent, self.isOffered, self.pause) = (hikes, sent, isOffered, pause)
        sender = HikeSender(hikes: hikes, sent: sent, box: box)
        look()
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
        try hikes.cut(of: hike, leavingOut: reach, used: try sent.circles, secret: sent.secret())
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

    /// These hikes are to be deleted. In Apple Health that takes a while, and a round that is under way would go on meanwhile.
    /// Throws when that can't be written down. Then `delete` didn't begin.
    func deleting<Result>(_ isToGo: (HikeRecording.ID) -> Bool, _ delete: () async -> Result) async throws -> Result {
        try stopSending(isToGo)
        return await delete()
    }

    /// Right before these hikes are deleted, which can fail.
    func stopSending(_ isToGo: (HikeRecording.ID) -> Bool) throws {
        try sent.stopSending(isToGo)
        look()
    }

    /// The hike was deleted here, so its copy goes too. If this fails, the next round notices that it is gone.
    func forget(_ hike: HikeRecording.ID) {
        sent.forget { $0 == hike }
        run()
    }

    /// Tries what waits. Without anything that waits, it connects to nothing.
    func run() {
        look()
        guard mayConnect() else { return tryLater() }
        next?.cancel()
        rounds += 1
        Task {
            problem = await sender.run { @MainActor [mayConnect] in mayConnect() }
            rounds -= 1
            look()
            tryLater()
        }
    }

    /// Whatever stopped the last try, also a hike that then didn't begin.
    private func tryLater() {
        next?.cancel()
        guard isInFront, (try? sent.isWaiting) ?? true else { return }
        next = Task { [pause] in
            repeat {
                do { try await Task.sleep(for: pause) } catch { return }
            } while !mayConnect()
            // The app can have been left right after the time was up.
            if !Task.isCancelled { run() }
        }
    }

    /// A hike begins. What is on its way stops at once, and is tried again after the hike.
    func stop() { sender.stop() }

    /// When they can't be read now, they are as they were.
    private func look() { if let now = try? sent.states { states = now } }
}

extension HikeCut.Reach: Codable {}

#if DEBUG
    /// A folder in place of the service, for UI tests. A file named `offline` in it means that there is no connection, one
    /// named `full` that the service is there but takes nothing now, and one named `slow` that nothing arrives before it is
    /// gone. Meanwhile there is `under-way`, and `stopped` once the app has given up.
    struct TestBox: HikeBox {
        private let folder: URL
        /// Where the app notes what was sent.
        let sent: URL
        /// Between two tries. Nil when the test doesn't say.
        let pause: Duration?

        /// Nil when the test brings none along.
        init?() {
            guard let path = ProcessInfo.processInfo.environment["HIKES_TO"] else { return nil }
            folder = URL(filePath: path, directoryHint: .isDirectory)
            sent = folder.deletingLastPathComponent().appending(path: "Sent", directoryHint: .isDirectory)
            pause = ProcessInfo.processInfo.environment["HIKES_PAUSE"].flatMap(Double.init).map { .seconds($0) }
        }

        private func isThere(_ name: String) -> Bool {
            FileManager.default.fileExists(atPath: folder.appending(path: name).path)
        }

        private func mark(_ name: String) { try? Data().write(to: folder.appending(path: name)) }

        private func connect() throws(HikeBoxProblem) {
            if isThere("offline") { throw .noConnection }
            if isThere("full") { throw .notNow }
        }

        func put(_ body: Data, as name: String) async throws(HikeBoxProblem) {
            try connect()
            if isThere("slow") {
                mark("under-way")
                while isThere("slow") {
                    do { try await Task.sleep(for: .milliseconds(100)) } catch {
                        mark("stopped")
                        throw .broken
                    }
                }
            }
            do { try body.write(to: folder.appending(path: "\(name).json")) } catch { throw .notNow }
        }

        func remove(_ name: String, key: Data) async throws(HikeBoxProblem) {
            try connect()
            try? FileManager.default.removeItem(at: folder.appending(path: "\(name).json"))
        }
    }
#endif
