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
        /// Those that were taken back. None is taken under such a name any more.
        var marks: Set<String> = []
        /// The connection breaks before the hike has arrived, which it still does later.
        var isLate = false
        var late: [String: Data] = [:]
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
            if let problem { return problem }
            if state.isLate {
                state.late[name] = body
                return .broken
            }
            if state.marks.contains(name) { return .refused }
            state.hikes[name] = body
            return state.losesAnswers ? .broken : nil
        }
        if let problem { throw problem }
    }

    /// What the connection held back arrives.
    func arriveLate() {
        state.withLock { state in
            for (name, body) in state.late where !state.marks.contains(name) { state.hikes[name] = body }
            state.late = [:]
        }
    }

    func remove(_ name: String, key: Data) async throws(HikeBoxProblem) {
        let problem = state.withLock { state -> HikeBoxProblem? in
            state.asked.append("remove")
            let problem = state.problems.isEmpty ? nil : state.problems.removeFirst()
            if problem == nil, SHA256.hash(data: key).hex == name {
                state.hikes[name] = nil
                state.marks.insert(name)
            }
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
        return (hike, try hikes.cut(of: hike, leavingOut: .quarterMile, used: try sent.circles, secret: sent.secret()))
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
        #expect(try Set(sent.circles) == Set(cut.circles.map(\.middle)))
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

    /// The connection broke while the hike was on its way, and the hiker took it back before it had arrived. Whatever the service
    /// says to the next try, it has to hear of that, or the hike would stay there and nobody would have its key.
    @Test(arguments: [nil, HikeBoxProblem.refused, .noConnection, .broken])
    func whatArrivesAfterItWasTakenBackDoesNotStay(next: HikeBoxProblem?) async throws {
        let (hike, cut) = try hike()
        try sent.send(cut, of: hike.id)
        box.state.withLock { $0.isLate = true }
        #expect(await run() == .broken)
        #expect(box.hikes.isEmpty)
        box.state.withLock {
            $0.isLate = false
            if let next { $0.problems = [next] }
        }
        // While it is tried once more.
        box.onPut.withLock { onPut in onPut = { [sent] in try? sent.takeBack(hike.id) } }
        await run()
        await run()
        #expect(sent.states == [hike.id: .takenBack])
        box.arriveLate()
        #expect(box.hikes.isEmpty)
    }

    @Test func aHikeThatBeginsStopsWhatIsOnItsWay() async throws {
        let (one, cut) = try hike()
        let (two, other) = try hike(5000)
        try sent.send(cut, of: one.id)
        try sent.send(other, of: two.id)
        let (began, hasBegun) = AsyncStream.makeStream(of: Void.self)
        box.state.withLock { $0.isLate = true }
        box.onPut.withLock { onPut in
            onPut = {
                hasBegun.yield()
                // A slow connection.
                try? await Task.sleep(for: .seconds(20))
            }
        }
        async let first = sender.run { true }
        for await _ in began { break }
        // Another round waits behind it.
        async let second = sender.run { true }
        try await Task.sleep(for: .milliseconds(300))
        let stopped = ContinuousClock.now
        sender.stop()
        let problems = [await first, await second]
        #expect(ContinuousClock.now - stopped < .seconds(10))
        #expect(problems == [nil, nil])
        #expect(box.asked == ["put"])
        #expect(sent.states == [one.id: .waiting, two.id: .waiting])

        // After the hike, also when the first has arrived meanwhile.
        box.arriveLate()
        box.state.withLock { $0.isLate = false }
        box.onPut.withLock { $0 = nil }
        #expect(await run() == nil)
        #expect(sent.states == [one.id: .sent, two.id: .sent])
        #expect(box.hikes.count == 2)
    }

    /// The same with a real connection: it is closed at once.
    @Test func aHikeThatBeginsClosesTheConnection() async throws {
        let (hike, cut) = try hike()
        try sent.send(cut, of: hike.id)
        let server = try await Listener()
        defer { server.stop() }
        server.isSilent.withLock { $0 = true }
        let sender = HikeSender(hikes: hikes, sent: sent, box: WebHikeBox(base: server.base))
        async let problem = sender.run { true }
        for _ in 0..<500 where server.got.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        sender.stop()
        #expect(await problem == nil)
        #expect(sent.entries.first?.state == .waiting && sent.entries.first?.mayBeThere == true)
        for _ in 0..<500 where server.closed.withLock({ $0 }) == 0 { try await Task.sleep(for: .milliseconds(10)) }
        #expect(server.closed.withLock { $0 } == 1)
        // Taken back during the hike, it still has to be taken back there.
        try sent.takeBack(hike.id)
        #expect(sent.states == [hike.id: .takingBack])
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

    // MARK: A file that can't be read

    private var copies: [URL] {
        ((try? FileManager.default.contentsOfDirectory(
            at: file.deletingLastPathComponent(), includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.lastPathComponent != "sent.json" }
    }

    /// Three hikes that were sent.
    private func threeSent() async throws -> [HikeRecording] {
        var all: [HikeRecording] = []
        for north in [0.0, 5000, 10_000] {
            let (hike, cut) = try hike(north)
            try sent.send(cut, of: hike.id)
            all.append(hike)
        }
        await run()
        #expect(box.hikes.count == 3)
        return all
    }

    /// Changes the text of the file from the outside.
    private func damage(_ change: (inout [String]) -> Void) throws -> Data {
        var lines = try String(contentsOf: file, encoding: .utf8).components(separatedBy: "\n")
        change(&lines)
        let damaged = Data(lines.joined(separator: "\n").utf8)
        try damaged.write(to: file)
        return damaged
    }

    @Test func oneDamagedHikeDoesNotTakeTheOthersAlong() async throws {
        let hikes = try await threeSent()
        let secret = try sent.secret()
        let damaged = try damage { $0[$0.count - 2] = String($0[$0.count - 2].dropLast(20)) }
        #expect(sent.states == [hikes[0].id: .sent, hikes[2].id: .sent])
        #expect(try sent.secret() == secret)
        // Looking changes nothing.
        #expect(try Data(contentsOf: file) == damaged && copies.isEmpty)
        // The next change keeps what was there.
        try sent.takeBack(hikes[2].id)
        #expect(try copies.map { try Data(contentsOf: $0) } == [damaged])
        await run()
        #expect(sent.states == [hikes[0].id: .sent, hikes[2].id: .takenBack])
        #expect(box.hikes.count == 2)
        #expect(copies.count == 1)
        let folder = try file.deletingLastPathComponent().resourceValues(forKeys: [.isExcludedFromBackupKey])
        #expect(folder.isExcludedFromBackup == true)
    }

    /// As long as its key can be read, a hike can be taken back.
    @Test(arguments: ["line", "circles", "state", "mayBeThere", "hike"])
    func aHikeWithAKeyCanStillBeTakenBack(damaged: String) async throws {
        let hikes = try await threeSent()
        _ = try damage { lines in
            // The outer "hike" is before an object, and this is the id in it.
            let field = damaged == "hike" ? #""hike":""# : #""\#(damaged)":"#
            let broken = damaged == "hike" ? field + "?" : field + #""?","was":"#
            #expect(lines[3].contains(field))
            lines[3] = lines[3].replacing(field, with: broken)
        }
        let isKnown = damaged != "hike"
        #expect(sent.entries.count == 3)
        #expect(sent.states.count == (isKnown ? 3 : 2))
        if damaged == "state" { #expect(sent.states[hikes[1].id] == .takingBack) }
        if damaged == "line" { #expect(sent.states[hikes[1].id] == .sent) }
        // Nobody could take back one without an id, so that happens by itself.
        if isKnown { try sent.takeBack(hikes[1].id) }
        await run()
        #expect(box.hikes.count == 2)
    }

    @Test func aDamagedSecretIsMadeAnewAndTheRestStays() async throws {
        let hikes = try await threeSent()
        let circles = try sent.circles
        let damaged = try damage { $0[1] = "{\"secret\":\"" }
        #expect(try sent.secret().count == 32)
        #expect(try copies.map { try Data(contentsOf: $0) } == [damaged])
        #expect(sent.states.count == 3 && Set(sent.states.keys) == Set(hikes.map(\.id)))
        // The next hike from there still gets the circle it had.
        #expect(try sent.circles == circles)
    }

    @Test func nothingButDamageIsKeptToo() throws {
        _ = try sent.secret()
        let damaged = Data([0xFF, 0x00, 0x0A, 0x7B])
        try damaged.write(to: file)
        #expect(sent.states.isEmpty)
        #expect(try sent.secret().count == 32)
        #expect(try copies.map { try Data(contentsOf: $0) } == [damaged])
        // Once, and not with every change.
        try sent.send(try hike().1, of: UUID())
        #expect(copies.count == 1)
    }

    @Test func writesNothingWhenItCannotKeepACopy() throws {
        let secret = try sent.secret()
        let damaged = Data("?".utf8)
        try damaged.write(to: file)
        var full = sent
        full.disk.willWrite = { throw CocoaError(.fileWriteOutOfSpace) }
        #expect(throws: (any Error).self) { try full.secret() }
        #expect(try Data(contentsOf: file) == damaged)
        #expect(try sent.secret() != secret)
    }

    @Test func aCopyGoesOnceNoKeyInItIsGoodForAnything() throws {
        _ = try sent.secret()
        for days in [365.0, 367] {
            let copy = file.deletingLastPathComponent().appending(path: "sent-damaged-\(days).json")
            try Data().write(to: copy)
            try FileManager.default.setAttributes(
                [.modificationDate: Date(timeIntervalSinceNow: -days * 86_400)], ofItemAtPath: copy.path)
        }
        // The app opens again, and nothing is sent.
        _ = SentHikes(folder: file.deletingLastPathComponent())
        #expect(copies.map(\.lastPathComponent) == ["sent-damaged-365.0.json"])
    }

    /// As on a locked phone: the file is there, and nobody can read it now.
    @Test func neverWritesOverAFileThatCannotBeReadNow() async throws {
        let hikes = try await threeSent()
        let (another, cut) = try hike(15_000)
        let before = try Data(contentsOf: file)
        let files = FileManager.default
        try files.setAttributes([.posixPermissions: 0], ofItemAtPath: file.path)
        #expect(throws: (any Error).self) { try sent.secret() }
        #expect(throws: (any Error).self) { try sent.circles }
        #expect(throws: (any Error).self) { try sent.readStates() }
        #expect(throws: (any Error).self) { try sent.send(cut, of: another.id) }
        #expect(throws: (any Error).self) { try sent.takeBack(hikes[0].id) }
        #expect(throws: (any Error).self) { try sent.forget(hikes[0].id) }
        await run()
        #expect(box.asked.count == 3)
        try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        #expect(try Data(contentsOf: file) == before && copies.isEmpty)
        #expect(sent.states.count == 3)
    }

    /// Whatever isn't as this version writes it is kept before anything is written over it, also when it is good JSON.
    @Test(arguments: [
        // All in one, as it once was.
        #"{"version":1,"secret":"AAAA","hikes":[{"state":"sent","key":"AAAA","circles":[],"mayBeThere":true}]}"#,
        #"{"version":2,"count":0,"hikes":[{"state":"sent"}]}"# + "\n{}",
        #"{"version":1}"#, #"{"version":1,"count":0}"#, #"{"version":3,"count":0}"#, #"{"version":"2","count":0}"#,
        // Without what says how many hikes there are, or without the hikes.
        #"{"version":2}"#, #"{"version":2,"count":1}"#, #"{"count":0}"#, "{}", "[]", "",
    ])
    func aFileThatIsNotUnderstoodIsKept(text: String) throws {
        _ = try sent.secret()
        let strange = Data(text.utf8)
        try strange.write(to: file)
        #expect(sent.states.isEmpty)
        let (hike, cut) = try hike()
        try sent.send(cut, of: hike.id)
        #expect(sent.states == [hike.id: .waiting])
        #expect(try copies.map { try Data(contentsOf: $0) } == [strange])
    }

    /// The hikes in it that can be read go on, from another version too.
    @Test(arguments: [#"{"version":1}"#, #"{"version":3,"count":4}"#, #"{"version":2}"#, "?"])
    func theHikesOfAnotherVersionStay(head: String) async throws {
        let hikes = try await threeSent()
        let secret = try sent.secret()
        let strange = try damage { $0[0] = head }
        #expect(sent.states.count == 3)
        #expect(try sent.secret() == secret)
        try sent.takeBack(hikes[0].id)
        #expect(try copies.map { try Data(contentsOf: $0) } == [strange])
        await run()
        #expect(box.hikes.count == 2)
    }

    /// Cut off right between two hikes, so that each line is good.
    @Test(arguments: 1...4) func noticesThatHikesAreMissing(kept: Int) async throws {
        let hikes = try await threeSent()
        let short = try damage { $0 = Array($0.prefix(kept)) }
        #expect(sent.states.count == max(kept - 2, 0))
        try sent.send(try hike(15_000).1, of: UUID())
        #expect(try copies.map { try Data(contentsOf: $0) } == [short])
        #expect(hikes.count == 3)
    }

    /// "Delete all hikes" takes the copies along, but not before what was sent is taken back.
    @Test func noCopyStaysWithoutAnyHike() async throws {
        let all = try await threeSent()
        _ = try damage { $0[2] = "?" }
        try sent.takeBack(all[2].id)
        await run()
        #expect(copies.count == 1)
        for hike in all.dropLast() {
            try hikes.delete(hike)
            try sent.forget(hike.id)
        }
        await run()
        // One hike is still here.
        #expect(copies.count == 1)
        try sent.send(try hikes.cut(of: all[2], leavingOut: .quarterMile, used: [], secret: sent.secret()), of: all[2].id)
        await run()
        try hikes.delete(all[2])
        try sent.forget(all[2].id)
        box.state.withLock { $0.problems = [.noConnection] }
        #expect(await run() == .noConnection)
        #expect(copies.count == 1)
        await run()
        #expect(sent.entries.isEmpty && copies.isEmpty)
        // The secret is as good as before.
        #expect(try sent.secret().count == 32)
    }
}
