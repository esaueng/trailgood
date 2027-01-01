import Foundation
import Synchronization
import Testing

@testable import TrailKit

/// When the app tries again by itself. What is sent and taken back is tested in TrailKit.
@MainActor
struct SendingTests {
    /// The service. It takes nothing for as long as a test wants.
    private final class Box: HikeBox {
        let isFull = Mutex(true)
        let asked = Mutex(0)
        let puts = Mutex(0)
        /// The service takes its time with a hike until a test lets it go on.
        let isSlow = Mutex(true)

        func put(_ body: Data, as name: String) async throws(HikeBoxProblem) {
            puts.withLock { $0 += 1 }
            while isSlow.withLock(\.self) { try? await Task.sleep(for: .milliseconds(10)) }
        }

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

    /// Two hikes that the hiker has sent. The first is on its way, and the service takes its time with it. The second waits behind it.
    private func twoHikes(_ disk: Disk = Disk()) async throws -> (
        store: HikeStore, hikes: [HikeRecording], sending: Sending
    ) {
        struct Content: Encodable {
            var made = Date()
            var line = [
                "pieces": [[Coordinate(latitude: 44, longitude: -85), Coordinate(latitude: 44.01, longitude: -85)]]
            ]
            var circles: [Coordinate] = []
        }
        let place = folder.appending(path: "Two", directoryHint: .isDirectory)
        let store = HikeStore(root: folder.appending(path: "Two hikes", directoryHint: .isDirectory))
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
        var hikes: [HikeRecording] = []
        for key in ["1b", "2c"] {
            var hike = HikeRecording(hike: .withoutTrail(named: "Walk"), startedAt: 1_000_000)
            hike.endedAt = 1_003_600
            try store.save(hike)
            hikes.append(hike)
            let name = "\(String(repeating: key, count: 32)).\(hike.id.uuidString).waiting"
            try JSONEncoder().encode(Content()).write(to: place.appending(path: name))
        }
        box.isFull.withLock { $0 = false }
        var sent = SentHikes(folder: place)
        sent.disk = disk
        let sending = Sending(
            store, sent: sent, box: box, isOffered: true, pause: .milliseconds(100))
        sending.mayConnect = { true }
        sending.run()
        try await until { box.puts.withLock(\.self) == 1 }
        return (store, hikes, sending)
    }

    /// Apple Health is slow: the first hike arrives meanwhile, and the round goes on to its end.
    private func slowHealth(_ sending: Sending) async {
        box.isSlow.withLock { $0 = false }
        for _ in 0..<500 where sending.isBusy { try? await Task.sleep(for: .milliseconds(10)) }
    }

    @Test(.timeLimit(.minutes(1)), arguments: [false, true], [0, 1])
    func aHikeIsNotSentWhileItIsDeleted(isDeleted: Bool, which: Int) async throws {
        let (store, hikes, sending) = try await twoHikes()
        let (hike, other) = (hikes[which], hikes[1 - which])
        let canDelete = try await sending.deleting({ $0 == hike.id }) {
            await slowHealth(sending)
            return isDeleted
        }
        #expect(!sending.isBusy)
        if canDelete {
            try store.delete(hike)
            sending.forget(hike.id)
        }
        // Also not with a later round.
        sending.run()
        try await until { !sending.isBusy }
        // The first was on its way, so it is taken back. The second never left. The other one of the two goes as always.
        #expect(box.puts.withLock(\.self) == (which == 0 ? 2 : 1))
        #expect(asked == (which == 0 ? 1 : 0))
        #expect(sending.states == (isDeleted ? [other.id: .sent] : [hike.id: .takenBack, other.id: .sent]))
    }

    /// Apple Health could fail as well, and then a hike that is still here would be sent. So the deletion doesn't even begin.
    @Test(.timeLimit(.minutes(1))) func nothingIsDeletedWhenStoppingCannotBeWrittenDown() async throws {
        final class Full: Sendable { let isNow = Mutex(false) }
        let full = Full()
        let (store, hikes, sending) = try await twoHikes(
            Disk(willWrite: { if full.isNow.withLock(\.self) { throw CocoaError(.fileWriteOutOfSpace) } }))
        full.isNow.withLock { $0 = true }
        for these in [Set([hikes[1].id]), Set(hikes.map(\.id))] {
            var hasBegun = false
            await #expect(throws: CocoaError.self) { try await sending.deleting(these.contains) { hasBegun = true } }
            #expect(!hasBegun)
        }
        #expect(store.all().count == 2)
        let written = SentHikes(folder: folder.appending(path: "Two", directoryHint: .isDirectory))
        #expect(try written.states == [hikes[0].id: .leaving, hikes[1].id: .waiting])
        #expect(store.noneDeleted().text == "2 hikes couldn’t be deleted. Try again.")
        #expect(store.noneDeleted(except: [hikes[0].id]).left == [hikes[1].id])
        // Once there is room, the next try works.
        full.isNow.withLock { $0 = false }
        try await sending.deleting({ _ in true }) { await slowHealth(sending) }
        try await until { !sending.isBusy }
        #expect(sending.states == [hikes[0].id: .takenBack, hikes[1].id: .takenBack])
        #expect(box.puts.withLock(\.self) == 1)
    }

    @Test(.timeLimit(.minutes(1)), arguments: [false, true])
    func whatWaitsIsNotSentWhileAllHikesAreDeleted(isDeleted: Bool) async throws {
        let (store, hikes, sending) = try await twoHikes()
        let deleted: [HikeRecording] = try await sending.deleting({ _ in true }) {
            await slowHealth(sending)
            return isDeleted ? hikes : []
        }
        #expect(!sending.isBusy)
        for hike in deleted {
            try store.delete(hike)
            sending.forget(hike.id)
        }
        try await until { !sending.isBusy }
        // The one that was on its way was taken back. The other one never left.
        #expect(box.puts.withLock(\.self) == 1 && asked == 1)
        #expect(sending.states == (isDeleted ? [:] : [hikes[0].id: .takenBack, hikes[1].id: .takenBack]))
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
