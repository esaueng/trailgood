import Foundation
import Synchronization
import Testing
import TrailKit

/// When the app tries again by itself. What is sent and taken back is tested in TrailKit.
@MainActor
struct SendingTests {
    /// The service. It takes nothing for as long as a test wants.
    private final class Box: HikeBox {
        let isFull = Mutex(true)
        let asked = Mutex(0)

        func put(_ body: Data, as name: String) async throws(HikeBoxProblem) { throw .refused }

        func remove(_ name: String, key: Data) async throws(HikeBoxProblem) {
            asked.withLock { $0 += 1 }
            if isFull.withLock({ $0 }) { throw .notNow }
        }
    }

    private let folder = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    private let box = Box()
    private let sent: SentHikes
    private let sending: Sending
    private var asked: Int { box.asked.withLock { $0 } }
    private var isWaiting: Bool { get throws { try sent.isWaiting } }

    /// The line of a deleted hike has to be taken back.
    init() throws {
        let place = folder.appending(path: "Sent", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
        try Data().write(to: place.appending(path: "\(String(repeating: "5a", count: 32)).gone.takingBack"))
        sent = SentHikes(folder: place)
        sending = Sending(
            HikeStore(root: folder.appending(path: "Hikes", directoryHint: .isDirectory)), sent: sent, box: box,
            isOffered: true, pause: .milliseconds(100))
        sending.mayConnect = { true }
    }

    private func until(_ isTrue: () throws -> Bool) async throws {
        for _ in 0..<500 where try !isTrue() { try await Task.sleep(for: .milliseconds(10)) }
        #expect(try isTrue())
    }

    @Test func triesAgainUntilItWorksAndThenRests() async throws {
        sending.isInFront = true
        sending.run()
        try await until { asked >= 3 }
        #expect(try isWaiting)
        box.isFull.withLock { $0 = false }
        try await until { try !isWaiting }
        let last = asked
        try await Task.sleep(for: .milliseconds(500))
        #expect(asked == last)
    }

    @Test func restsWhileTheAppIsAway() async throws {
        sending.isInFront = true
        sending.run()
        try await until { asked >= 2 }
        sending.isInFront = false
        try await until { !sending.isBusy }
        let last = asked
        try await Task.sleep(for: .milliseconds(500))
        #expect(asked == last)
        // Left before it was open: one round, and none after that.
        sending.run()
        try await Task.sleep(for: .milliseconds(500))
        #expect(asked == last + 1)
    }

    /// The time for the next try is up, and the app is left before that try could begin.
    @Test func doesNotBeginAnotherTryOnceTheAppIsAway() async throws {
        sending.isInFront = true
        sending.run()
        try await until { asked >= 1 && !sending.isBusy }
        let last = asked
        // Everything else waits for this.
        usleep(300_000)
        sending.isInFront = false
        try await Task.sleep(for: .milliseconds(500))
        #expect(asked == last)
    }

    /// Going on with a hike can fail. Nothing else tells that it may connect again then.
    @Test(arguments: [false, true]) func triesAgainAfterAHikeThatDidNotBegin(isOpenedMeanwhile: Bool) async throws {
        sending.isInFront = true
        sending.run()
        try await until { asked >= 1 && !sending.isBusy }
        sending.mayConnect = { false }
        sending.stop()
        let last = asked
        // Nothing during it, also when the app is opened.
        if isOpenedMeanwhile { sending.run() }
        try await Task.sleep(for: .milliseconds(500))
        #expect(asked == last)
        box.isFull.withLock { $0 = false }
        sending.mayConnect = { true }
        try await until { try !isWaiting }
        #expect(asked == last + 1)
    }
}
