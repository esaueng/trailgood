import CryptoKit
import Foundation
import Synchronization
import Testing
import WaterKit

@testable import TrailKit

/// A service that keeps what it gets in memory, and does wrong whatever a test wants.
final class FakeHikeBox: HikeBox {
    struct State {
        var hikes: [String: Data] = [:]
        /// What happens to the next requests, in order. Nil when one goes well.
        var problems: [HikeBoxProblem?] = []
        /// It takes the hike, and the answer gets lost.
        var losesAnswers = false
        var asked: [String] = []
    }
    let state = Mutex(State())
    /// Runs while a hike is on its way.
    let onPut = Mutex<(@Sendable () async -> Void)?>(nil)

    var hikes: [String: Data] { state.withLock(\.hikes) }
    var asked: [String] { state.withLock(\.asked) }

    func put(_ body: Data, as name: String) async throws(HikeBoxProblem) {
        await onPut.withLock { $0 }?()
        let problem = state.withLock { state -> HikeBoxProblem? in
            state.asked.append("put")
            let problem = state.problems.isEmpty ? nil : state.problems.removeFirst()
            if problem == nil { state.hikes[name] = body }
            return problem ?? (state.losesAnswers ? .broken : nil)
        }
        if let problem { throw problem }
    }

    func remove(_ name: String, key: Data) async throws(HikeBoxProblem) {
        let problem = state.withLock { state -> HikeBoxProblem? in
            state.asked.append("remove")
            let problem = state.problems.isEmpty ? nil : state.problems.removeFirst()
            if problem == nil, SHA256.hash(data: key).hex == name { state.hikes[name] = nil }
            return problem
        }
        if let problem { throw problem }
    }
}

struct HikeSenderTests {
    private let folder: URL
    private let hikes: HikeStore
    private let sent: SentHikes
    private let box = FakeHikeBox()
    private let sender: HikeSender
    private var file: URL { folder.appending(path: "Sent/sent.json") }

    init() throws {
        folder = try temporaryFolder()
        hikes = HikeStore(root: folder.appending(path: "Hikes", directoryHint: .isDirectory))
        sent = SentHikes(folder: folder.appending(path: "Sent", directoryHint: .isDirectory))
        sender = HikeSender(hikes: hikes, sent: sent, box: box)
    }

    private func hike(_ north: Double = 0) throws -> (HikeRecording, HikeCut) {
        var walk = PacedWalk(from: (0, north))
        walk.go(to: (4000, north), speed: 2.5)
        let hike = try walk.saved(in: hikes)
        return (hike, try hikes.cut(of: hike, leavingOut: .quarterMile, used: sent.circles, secret: sent.secret()))
    }

    @discardableResult
    private func run(_ mayConnect: Bool = true) async -> HikeBoxProblem? { await sender.run { mayConnect } }

    @Test func isOffUntilTheServiceIsThere() { #expect(!SentHikes.isLive) }

    @Test func sendsOnlyTheLineAndOnlyAfterATap() async throws {
        let (hike, cut) = try hike()
        await run()
        #expect(box.asked.isEmpty)
        #expect(try sent.send(cut, of: hike.id))
        #expect(sent.states == [hike.id: .waiting])
        #expect(await run() == nil)
        #expect(sent.states == [hike.id: .sent])
        #expect(Array(box.hikes.values) == [cut.line.body])
        // The name is the hash of a key that only the phone has.
        let key = try #require(sent.entries.first?.key)
        #expect(key.count == 32)
        #expect(box.hikes.keys.first == SHA256.hash(data: key).hex)
        // Nothing goes twice.
        #expect(try !sent.send(cut, of: hike.id))
        await run()
        #expect(box.asked == ["put"])
    }

    @Test func waitsForAConnectionAndTheEndOfAHike() async throws {
        let (hike, cut) = try hike()
        try sent.send(cut, of: hike.id)
        #expect(await run(false) == nil)
        #expect(box.asked.isEmpty)
        for problem in [HikeBoxProblem.noConnection, .broken, .notNow] {
            box.state.withLock { $0.problems = [problem] }
            #expect(await run() == problem)
            #expect(sent.states == [hike.id: .waiting])
        }
        // Also after the app was closed.
        let again = HikeSender(hikes: hikes, sent: SentHikes(folder: file.deletingLastPathComponent()), box: box)
        #expect(await again.run { true } == nil)
        #expect(sent.states == [hike.id: .sent])
        #expect(box.hikes.count == 1)
    }

    @Test func whatHasNotLeftIsTakenBackWithoutAWord() async throws {
        let (hike, cut) = try hike()
        try sent.send(cut, of: hike.id)
        box.state.withLock { $0.problems = [.noConnection] }
        await run()
        try sent.takeBack(hike.id)
        #expect(sent.states == [hike.id: .takenBack])
        await run()
        #expect(box.asked == ["put"])
        #expect(sent.entries.first?.key == nil && sent.line(of: hike.id) == nil)
    }

    @Test func takesBackWhatWasSentAndSendsItAgain() async throws {
        let (hike, cut) = try hike()
        try sent.send(cut, of: hike.id)
        await run()
        let first = box.hikes.keys.first
        try sent.takeBack(hike.id)
        #expect(sent.states == [hike.id: .takingBack])
        box.state.withLock { $0.problems = [.noConnection] }
        #expect(await run() == .noConnection)
        #expect(sent.states == [hike.id: .takingBack])
        await run()
        #expect(sent.states == [hike.id: .takenBack])
        #expect(box.hikes.isEmpty)
        // With a new key, and around the same middles.
        #expect(try sent.send(cut, of: hike.id))
        await run()
        #expect(box.hikes.count == 1 && box.hikes.keys.first != first)
        #expect(Set(sent.circles) == Set(cut.circles.map(\.middle)))
    }

    /// Whatever became of the answer, nothing stays there that the hiker took back.
    @Test func takesBackWhatMayHaveArrived() async throws {
        let (hike, cut) = try hike()
        try sent.send(cut, of: hike.id)
        box.state.withLock { $0.losesAnswers = true }
        #expect(await run() == .broken)
        #expect(box.hikes.count == 1)
        // That there is no connection the next time doesn't change that.
        box.state.withLock { $0.problems = [.noConnection] }
        await run()
        try sent.takeBack(hike.id)
        #expect(sent.states == [hike.id: .takingBack])
        await run()
        #expect(box.hikes.isEmpty)
        #expect(sent.states == [hike.id: .takenBack])
    }

    @Test func takesBackWhatIsJustOnItsWay() async throws {
        for problem in [nil, HikeBoxProblem.noConnection, .refused] {
            let (hike, cut) = try hike()
            try sent.send(cut, of: hike.id)
            box.state.withLock { $0.problems = [problem] }
            box.onPut.withLock { onPut in
                onPut = { [sent] in try? sent.takeBack(hike.id) }
            }
            await run()
            #expect(box.hikes.isEmpty)
            #expect(sent.states[hike.id] == .takenBack)
        }
    }

    @Test func deletingAHikeTakesItsCopyBack() async throws {
        let (gone, cut) = try hike()
        let (kept, other) = try hike(5000)
        try sent.send(cut, of: gone.id)
        try sent.send(other, of: kept.id)
        await run()
        #expect(box.hikes.count == 2)
        try hikes.delete(gone)
        try sent.forget(gone.id)
        #expect(sent.states == [kept.id: .sent])
        // The file says nothing about it but what is needed to take it back.
        let entry = try #require(sent.entries.first)
        #expect(entry.hike == nil && entry.line == nil && entry.state == .takingBack)
        await run()
        #expect(Array(box.hikes.values) == [other.line.body])
        #expect(sent.entries.map(\.hike) == [kept.id])
    }

    /// Such as when the app was closed in between.
    @Test func noticesDeletedHikesByItself() async throws {
        let (gone, cut) = try hike()
        try sent.send(cut, of: gone.id)
        await run()
        try hikes.delete(gone)
        await run()
        #expect(box.hikes.isEmpty)
        #expect(sent.entries.isEmpty)
    }

    @Test func aHikeDeletedBeforeItLeftNeverLeaves() async throws {
        let (gone, cut) = try hike()
        try sent.send(cut, of: gone.id)
        try hikes.delete(gone)
        try sent.forget(gone.id)
        #expect(sent.entries.isEmpty)
        await run()
        #expect(box.asked.isEmpty)
    }

    @Test func saysWhenAHikeIsRefusedAndGoesOnWithTheNext() async throws {
        let (first, cut) = try hike()
        let (second, other) = try hike(5000)
        try sent.send(cut, of: first.id)
        try sent.send(other, of: second.id)
        box.state.withLock { $0.problems = [.refused] }
        #expect(await run() == nil)
        #expect(sent.states == [first.id: .refused, second.id: .sent])
        #expect(try sent.send(cut, of: first.id))
    }

    @Test func aHikeThatIsTooShortIsNotSent() throws {
        let cut = HikeCut([[at(0, 0), at(300, 0)]], hiding: [], by: .quarterMile, used: [], secret: Data())
        #expect(try !sent.send(cut, of: UUID()))
        #expect(sent.entries.isEmpty)
    }

    @Test func theNextHikeFromTheSamePlaceHasTheSameCircle() async throws {
        let (first, cut) = try hike()
        try sent.send(cut, of: first.id)
        let (_, next) = try hike(20)
        #expect(next.circles.map(\.middle) == cut.circles.map(\.middle))
        // Until then each has its own.
        try sent.forget(first.id)
        let (_, other) = try hike(20)
        #expect(other.circles.map(\.middle) != cut.circles.map(\.middle))
    }

    @Test func theSecretIsMadeOnceAndNotInBackups() throws {
        let secret = try sent.secret()
        #expect(secret.count == 32)
        #expect(try SentHikes(folder: file.deletingLastPathComponent()).secret() == secret)
        let values = try file.deletingLastPathComponent().resourceValues(forKeys: [.isExcludedFromBackupKey])
        #expect(values.isExcludedFromBackup == true)
    }

    /// The keys in it are the only ones.
    @Test func neverWritesOverTheFileOfANewerApp() throws {
        _ = try sent.secret()
        let newer = Data(#"{"version":2,"hikes":"other"}"#.utf8)
        try newer.write(to: file)
        #expect(throws: (any Error).self) { try sent.secret() }
        #expect(throws: (any Error).self) { try sent.takeBack(UUID()) }
        #expect(try Data(contentsOf: file) == newer)
    }
}
