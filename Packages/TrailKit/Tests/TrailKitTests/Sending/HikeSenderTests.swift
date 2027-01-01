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
    private var place: URL { folder.appending(path: "Sent", directoryHint: .isDirectory) }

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

    @Test func isLive() { #expect(SentHikes.isLive) }

    @Test func sendsOnlyTheLineAndOnlyAfterATap() async throws {
        let (hike, cut) = try hike()
        await run()
        #expect(box.asked.isEmpty)
        #expect(try sent.send(cut, of: hike.id))
        #expect(try sent.states == [hike.id: .waiting])
        #expect(await run() == nil)
        #expect(try sent.states == [hike.id: .sent])
        #expect(Array(box.hikes.values) == [cut.line.body])
        // The name is the hash of a key that only the phone has.
        let key = try #require(try sent.entries.first?.key)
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
            #expect(try sent.states == [hike.id: problem == .noConnection ? .waiting : .leaving])
        }
        // Also after the app was closed.
        let again = HikeSender(hikes: hikes, sent: SentHikes(folder: place), box: box)
        #expect(await again.run { true } == nil)
        #expect(try sent.states == [hike.id: .sent])
        #expect(box.hikes.count == 1)
    }

    /// All hikes are to be deleted, which can take a while and fail. A round that is under way doesn't go on with them.
    @Test func whatIsToBeDeletedIsNotSentAnyMore() async throws {
        let (first, firstCut) = try hike()
        let (second, secondCut) = try hike(20_000)
        let (kept, keptCut) = try hike(40_000)
        for (hike, cut) in [(first, firstCut), (second, secondCut), (kept, keptCut)] { try sent.send(cut, of: hike.id) }
        let onItsWay = Mutex<HikeRecording.ID?>(nil)
        box.onPut.withLock { [sent, kept] in
            $0 = {
                // The first of the two that are to go. The other one still waits.
                guard let states = try? sent.states, states[kept.id] == .sent || states[kept.id] == .waiting,
                    let now = states.first(where: { $0.value == .leaving })?.key, now != kept.id
                else { return }
                onItsWay.withLock { $0 = $0 ?? now }
                try? sent.stopSending { $0 != kept.id }
            }
        }
        #expect(await run() == nil)
        // What was on its way has arrived, and was taken back in the same round.
        #expect(onItsWay.withLock(\.self) != nil)
        #expect(try sent.states == [first.id: .takenBack, second.id: .takenBack, kept.id: .sent])
        #expect(box.asked.count { $0 == "put" } == 2 && box.asked.count { $0 == "remove" } == 1)
        #expect(Array(box.hikes.values) == [keptCut.line.body])
        // They are still here, so they can be sent again, but only after another tap.
        await run()
        #expect(box.asked.count == 3)
        box.onPut.withLock { $0 = nil }
        #expect(try sent.send(secondCut, of: second.id))
        await run()
        #expect(try sent.states[second.id] == .sent)
    }

    /// The disk fails after so many changes, or the app is closed there, and then it is opened again.
    @Test(arguments: 0..<8) func allOrNoneOfThemAreStopped(changes: Int) async throws {
        let (first, firstCut) = try hike()
        let (second, secondCut) = try hike(20_000)
        // The first may have arrived.
        try sent.send(firstCut, of: first.id)
        box.state.withLock { $0.problems = [.broken] }
        await run()
        try sent.send(secondCut, of: second.id)
        let left = Mutex(changes)
        var quits = sent
        quits.disk.willChange = {
            try left.withLock { left in
                left -= 1
                if left < 0 { throw CocoaError(.fileWriteOutOfSpace) }
            }
        }
        let isStopped = (try? quits.stopSending { _ in true }) != nil
        // The write and its name come first.
        #expect(isStopped == (changes >= 2))
        #expect(
            try sent.states
                == (isStopped
                    ? [first.id: .takingBack, second.id: .takenBack] : [first.id: .leaving, second.id: .waiting]))
        // While the disk is still full, and once it works again.
        var full = sent
        full.disk.willWrite = { throw CocoaError(.fileWriteOutOfSpace) }
        if isStopped { await HikeSender(hikes: hikes, sent: full, box: box).run { true } }
        let again = HikeSender(hikes: hikes, sent: SentHikes(folder: place), box: box)
        await again.run { true }
        #expect(box.asked.count { $0 == "put" } == (isStopped ? 1 : 3))
        #expect(
            try sent.states
                == (isStopped ? [first.id: .takenBack, second.id: .takenBack] : [first.id: .sent, second.id: .sent]))
        #expect(!FileManager.default.fileExists(atPath: place.appending(path: "stopped").path))
        #expect(!FileManager.default.fileExists(atPath: place.appending(path: "stopped.new").path))
    }

    /// The hike couldn't be deleted, and the mark is still there.
    @Test(arguments: [false, true]) func anotherTapSendsWhatWasStopped(isDamaged: Bool) async throws {
        let (hike, cut) = try hike()
        let (other, otherCut) = try self.hike(20_000)
        for (hike, cut) in [(hike, cut), (other, otherCut)] { try sent.send(cut, of: hike.id) }
        let left = Mutex(2)
        var quits = sent
        quits.disk.willChange = {
            try left.withLock { left in
                left -= 1
                if left < 0 { throw CocoaError(.fileWriteOutOfSpace) }
            }
        }
        try quits.stopSending { $0 == hike.id }
        let mark = place.appending(path: "stopped")
        #expect(FileManager.default.fileExists(atPath: mark.path))
        if isDamaged { try Data("?".utf8).write(to: mark) }
        // Without knowing which it was, neither goes by itself.
        #expect(try sent.states == [hike.id: .takenBack, other.id: isDamaged ? .takenBack : .waiting])
        #expect(try sent.send(cut, of: hike.id))
        #expect(try sent.states[hike.id] == .waiting)
        await run()
        #expect(try sent.states == [hike.id: .sent, other.id: isDamaged ? .takenBack : .sent])
        #expect(!FileManager.default.fileExists(atPath: mark.path))
    }

    /// The service deletes a line after 365 days. If the answer was lost, sending it again then would keep it for another year.
    @Test func whatMayHaveArrivedLongAgoIsNotSentAgain() async throws {
        let (hike, cut) = try hike()
        try sent.send(cut, of: hike.id)
        box.state.withLock { $0.losesAnswers = true }
        #expect(await run() == .broken)
        #expect(try sent.states == [hike.id: .leaving])
        box.state.withLock { $0.losesAnswers = false }
        func open(afterDays days: Double) async -> HikeBoxProblem? {
            var later = SentHikes(folder: place)
            later.now = { Date(timeIntervalSinceNow: days * 86_400) }
            return await HikeSender(hikes: hikes, sent: later, box: box).run { true }
        }
        // Deleted there meanwhile.
        box.state.withLock { $0.hikes = [:] }
        #expect(await open(afterDays: 366) == nil)
        #expect(box.hikes.isEmpty)
        #expect(box.asked == ["put", "remove"])
        #expect(try sent.states == [hike.id: .takenBack])

        // The hiker can send it again, and while it would still be there, it is tried again.
        #expect(try sent.send(cut, of: hike.id))
        box.state.withLock { $0.losesAnswers = true }
        #expect(await run() == .broken)
        box.state.withLock { $0.losesAnswers = false }
        #expect(await open(afterDays: 200) == nil)
        #expect(box.hikes.count == 1)
        #expect(try sent.states == [hike.id: .sent])
    }

    @Test func whatHasNotLeftIsTakenBackWithoutAWord() async throws {
        let (hike, cut) = try hike()
        try sent.send(cut, of: hike.id)
        box.state.withLock { $0.problems = [.noConnection] }
        await run()
        try sent.takeBack(hike.id)
        #expect(try sent.states == [hike.id: .takenBack])
        await run()
        #expect(box.asked == ["put"])
    }

    @Test func takesBackWhatWasSentAndSendsItAgain() async throws {
        let (hike, cut) = try hike()
        try sent.send(cut, of: hike.id)
        await run()
        let first = box.hikes.keys.first
        try sent.takeBack(hike.id)
        #expect(try sent.states == [hike.id: .takingBack])
        box.state.withLock { $0.problems = [.noConnection] }
        #expect(await run() == .noConnection)
        #expect(try sent.states == [hike.id: .takingBack])
        await run()
        #expect(try sent.states == [hike.id: .takenBack])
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
        #expect(try sent.states == [hike.id: .takingBack])
        await run()
        #expect(box.hikes.isEmpty)
        #expect(try sent.states == [hike.id: .takenBack])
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
            // Without a connection it can only say so the next time.
            if problem == .noConnection { await run() }
            #expect(box.hikes.isEmpty)
            #expect(try sent.states[hike.id] == .takenBack)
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
        #expect(try sent.states == [hike.id: .takenBack])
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
        // Not by the clock, as the other tests can keep the computer busy for longer than that.
        let isCutOff = Mutex(false)
        box.onPut.withLock { onPut in
            onPut = {
                hasBegun.yield()
                // A slow connection.
                do { try await Task.sleep(for: .seconds(20)) } catch { isCutOff.withLock { $0 = true } }
            }
        }
        async let first = sender.run { true }
        for await _ in began { break }
        // Another round waits behind it.
        async let second = sender.run { true }
        try await Task.sleep(for: .milliseconds(300))
        sender.stop()
        let problems = [await first, await second]
        #expect(isCutOff.withLock { $0 })
        #expect(problems == [nil, nil])
        #expect(box.asked == ["put"])
        #expect(try sent.states.values.sorted { $0.rawValue < $1.rawValue } == [.leaving, .waiting])

        // After the hike, also when the first has arrived meanwhile.
        box.arriveLate()
        box.state.withLock { $0.isLate = false }
        box.onPut.withLock { $0 = nil }
        #expect(await run() == nil)
        #expect(try sent.states == [one.id: .sent, two.id: .sent])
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
        #expect(try sent.entries.first?.state == .leaving)
        for _ in 0..<500 where server.closed.withLock({ $0 }) == 0 { try await Task.sleep(for: .milliseconds(10)) }
        #expect(server.closed.withLock { $0 } == 1)
        // Taken back during the hike, it still has to be taken back there.
        try sent.takeBack(hike.id)
        #expect(try sent.states == [hike.id: .takingBack])
    }

    @Test func deletingAHikeTakesItsCopyBack() async throws {
        let (gone, cut) = try hike()
        let (kept, other) = try hike(5000)
        try sent.send(cut, of: gone.id)
        try sent.send(other, of: kept.id)
        await run()
        #expect(box.hikes.count == 2)
        try hikes.delete(gone)
        sent.forget { $0 == gone.id }
        #expect(try sent.states == [kept.id: .sent])
        // Only what is needed to take it back is left of it.
        let file = try #require(try files.first { $0.lastPathComponent.hasSuffix(".gone.takingBack") })
        #expect(try Data(contentsOf: file).isEmpty)
        await run()
        #expect(Array(box.hikes.values) == [other.line.body])
        #expect(try sent.entries.map(\.hike) == [kept.id])
    }

    /// Such as when the app was closed in between.
    @Test func noticesDeletedHikesByItself() async throws {
        let (gone, cut) = try hike()
        try sent.send(cut, of: gone.id)
        await run()
        try hikes.delete(gone)
        await run()
        #expect(box.hikes.isEmpty)
        #expect(try sent.entries.isEmpty)
    }

    @Test func aHikeDeletedBeforeItLeftNeverLeaves() async throws {
        let (gone, cut) = try hike()
        try sent.send(cut, of: gone.id)
        try hikes.delete(gone)
        sent.forget { $0 == gone.id }
        #expect(try sent.entries.isEmpty)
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
        // Either can be the first.
        let refused = try #require(try sent.states.first { $0.value == .refused }?.key)
        #expect(try sent.states.count == 2 && box.hikes.count == 1)
        #expect(try sent.send(refused == first.id ? cut : other, of: refused))
        await run()
        #expect(try Set(sent.states.values) == [.sent] && box.hikes.count == 2)
    }

    @Test func aHikeThatIsTooShortIsNotSent() throws {
        let cut = HikeCut([[at(0, 0), at(300, 0)]], hiding: [], by: .quarterMile, used: [], secret: Data())
        #expect(try !sent.send(cut, of: UUID()))
        #expect(try sent.entries.isEmpty)
    }

    @Test func theNextHikeFromTheSamePlaceHasTheSameCircle() async throws {
        let (first, cut) = try hike()
        try sent.send(cut, of: first.id)
        let (_, next) = try hike(20)
        #expect(next.circles.map(\.middle) == cut.circles.map(\.middle))
        // Until then each has its own.
        sent.forget { $0 == first.id }
        let (_, other) = try hike(20)
        #expect(other.circles.map(\.middle) != cut.circles.map(\.middle))
    }

    /// The files with a line, without the secret.
    private var files: [URL] {
        get throws {
            try FileManager.default.contentsOfDirectory(at: place, includingPropertiesForKeys: nil)
                .filter { $0.lastPathComponent != "secret" }
        }
    }

    @Test func theSecretIsMadeOnceAndNotInBackups() throws {
        let secret = try sent.secret()
        #expect(secret.count == 32)
        #expect(try SentHikes(folder: place).secret() == secret)
        let values = try place.resourceValues(forKeys: [.isExcludedFromBackupKey])
        #expect(values.isExcludedFromBackup == true)
    }

    // MARK: Files that are damaged or can't be read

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

    private func file(of hike: HikeRecording) throws -> URL {
        try #require(try files.first { $0.lastPathComponent.contains(hike.id.uuidString) })
    }

    /// Each kind of damage: cut off, empty, and other JSON.
    private static let damages: [@Sendable (Data) -> Data] = [
        { $0.dropLast() }, { _ in Data() }, { _ in Data(#"{"version":2,"count":0,"hikes":[]}"#.utf8) },
    ]

    /// The key is in its name, so it can be taken back all the same, and the others don't notice.
    @Test(arguments: 0..<3) func aDamagedFileReachesNothingElse(damage: Int) async throws {
        let all = try await threeSent()
        let (secret, others) = (try sent.secret(), try [all[0], all[2]].map { try Data(contentsOf: file(of: $0)) })
        let damaged = try file(of: all[1])
        let left = Self.damages[damage](try Data(contentsOf: damaged))
        try left.write(to: damaged)
        #expect(try Set(sent.states.values) == [.sent] && sent.states.count == 3)
        #expect(sent.line(of: all[1].id) == nil && sent.line(of: all[2].id) != nil)
        #expect(try sent.circles.count >= 2 && sent.secret() == secret)
        // It isn't sent twice, and nothing is written over it.
        let (another, cut) = try hike(15_000)
        try sent.send(cut, of: another.id)
        #expect(try !sent.send(try hike(5000).1, of: all[1].id))
        #expect(try Data(contentsOf: damaged) == left)
        #expect(try [all[0], all[2]].map { try Data(contentsOf: file(of: $0)) } == others)
        try sent.takeBack(all[1].id)
        await run()
        #expect(try sent.states[all[1].id] == .takenBack)
        #expect(box.hikes.count == 3)
        // And sent again, under another name.
        #expect(try sent.send(try hike(5000).1, of: all[1].id))
        await run()
        #expect(box.hikes.count == 4)
    }

    /// Damaged before an answer came. Only the service can refuse a line, so this one is taken back, and can be sent again then.
    @Test(arguments: [HikeBoxProblem.noConnection, .broken])
    func aDamagedFileThatWaitsIsTakenBack(problem: HikeBoxProblem) async throws {
        let (hike, cut) = try hike()
        try sent.send(cut, of: hike.id)
        box.state.withLock { state in
            if problem == .broken { state.losesAnswers = true } else { state.problems = [problem] }
        }
        await run()
        #expect(box.hikes.count == (problem == .broken ? 1 : 0))
        try Data("{".utf8).write(to: file(of: hike))
        box.state.withLock { ($0.losesAnswers, $0.problems) = (false, [.notNow]) }
        await run()
        if problem == .broken {
            // It is still there, and the page says so.
            #expect(try sent.states == [hike.id: .takingBack])
            #expect(try !sent.send(cut, of: hike.id))
            await run()
        }
        #expect(try sent.states == [hike.id: .takenBack])
        #expect(box.hikes.isEmpty)
        box.state.withLock { $0.problems = [] }
        #expect(try sent.send(cut, of: hike.id))
        await run()
        #expect(try sent.states == [hike.id: .sent])
        #expect(try box.hikes.count == 1 && files.count == 1)
    }

    /// The answer to the first try got lost, and the service doesn't take the second.
    @Test func whatMayHaveArrivedIsNotRefused() async throws {
        let (hike, cut) = try hike()
        try sent.send(cut, of: hike.id)
        box.state.withLock { $0.losesAnswers = true }
        await run()
        box.state.withLock { ($0.losesAnswers, $0.problems) = (false, [.refused, .noConnection]) }
        await run()
        #expect(try sent.states == [hike.id: .takingBack])
        await run()
        #expect(try sent.states == [hike.id: .takenBack] && box.hikes.isEmpty)
    }

    /// However a hike came to have two files: it is taken back when both are, whichever comes first.
    @Test(arguments: [("0", "f"), ("f", "0")], [SentHikes.State.sent, .leaving, .takingBack])
    func aHikeIsTakenBackWhenAllOfItIs(digits: (String, String), other: SentHikes.State) async throws {
        let (hike, cut) = try hike()
        try sent.send(cut, of: hike.id)
        let one = try file(of: hike)
        for (digit, state) in [(digits.0, SentHikes.State.sent), (digits.1, other)] {
            let key = try #require(Data(hex: String(repeating: digit, count: 64)))
            let entry = SentHikes.Entry(key: key, hike: hike.id, state: state)
            try FileManager.default.copyItem(at: one, to: place.appending(path: entry.fileName))
            box.state.withLock { $0.hikes[entry.name] = cut.line.body }
        }
        try FileManager.default.removeItem(at: one)
        #expect(try sent.states == [hike.id: .sent])
        try sent.takeBack(hike.id)
        for problems in [[HikeBoxProblem.broken], [nil, .broken]] {
            box.state.withLock { $0.problems = problems }
            #expect(await run() == .broken)
            #expect(try sent.states == [hike.id: .takingBack])
            #expect(try !sent.send(cut, of: hike.id))
        }
        #expect(box.hikes.count == 1)
        await run()
        #expect(try sent.states == [hike.id: .takenBack] && box.hikes.isEmpty)
    }

    /// The app quits after so many changes on the disk, and is opened again without a connection.
    @Test(arguments: 0..<5) func aDeletedHikeLeavesOnlyItsKey(changes: Int) async throws {
        let (hike, cut) = try hike()
        try sent.send(cut, of: hike.id)
        await run()
        let left = Mutex(changes)
        var quits = sent
        quits.disk.willChange = {
            try left.withLock { left in
                left -= 1
                if left < 0 { throw CocoaError(.userCancelled) }
            }
        }
        try hikes.delete(hike)
        quits.forget { $0 == hike.id }
        // As it is opened, before anything is asked.
        _ = HikeSender(hikes: hikes, sent: SentHikes(folder: place), box: box)
        #expect(try files.map { try Data(contentsOf: $0) } == [Data()])
        #expect(try sent.entries.map(\.state) == [.takingBack])
        #expect(box.asked == ["put"])
        await run()
        #expect(try files.isEmpty && box.hikes.isEmpty)
    }

    /// "Delete all hikes", with a damaged file and without a connection at first.
    @Test func nothingIsLeftOnceAllHikesAreDeleted() async throws {
        let all = try await threeSent()
        try Data("?".utf8).write(to: file(of: all[1]))
        for hike in all {
            try hikes.delete(hike)
            sent.forget { $0 == hike.id }
        }
        box.state.withLock { $0.problems = [.noConnection] }
        #expect(await run() == .noConnection)
        // A key goes only when its line is gone.
        #expect(try files.count == 3 && box.hikes.count == 3)
        await run()
        #expect(try files.isEmpty && box.hikes.isEmpty)
    }

    /// As on a locked phone: a file is there, and nobody can read it now.
    @Test func leavesAFileAloneThatCannotBeReadNow() async throws {
        let (one, cut) = try hike()
        let (two, other) = try hike(5000)
        try sent.send(cut, of: one.id)
        try sent.send(other, of: two.id)
        let locked = try file(of: one)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: locked.path)
        // Without all circles there is no new hike.
        #expect(throws: (any Error).self) { try sent.circles }
        #expect(await run() == .notNow)
        #expect(try sent.states == [one.id: .waiting, two.id: .sent])
        #expect(box.hikes.count == 1)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: locked.path)
        #expect(await run() == nil)
        #expect(try sent.states == [one.id: .sent, two.id: .sent])
        #expect(Set(box.hikes.values) == [cut.line.body, other.line.body])
    }

    @Test func aDamagedSecretChangesNoCircleThatWasSent() async throws {
        let (first, cut) = try hike()
        try sent.send(cut, of: first.id)
        await run()
        let secret = place.appending(path: "secret")
        let before = try Data(contentsOf: secret)
        try before.dropLast().write(to: secret)
        let (_, next) = try hike(20)
        #expect(next.circles.map(\.middle) == cut.circles.map(\.middle))
        #expect(try sent.secret().count == 32 && sent.secret() != before)
        // One that can't be read now stays.
        let now = try Data(contentsOf: secret)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: secret.path)
        #expect(throws: (any Error).self) { try sent.secret() }
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: secret.path)
        #expect(try sent.secret() == now)
    }

    /// Wherever the app or the disk stops, nothing goes without its key being here.
    @Test func nothingLeavesBeforeItsKeyIsSaved() async throws {
        let (hike, cut) = try hike()
        var full = sent
        full.disk.willWrite = { throw CocoaError(.fileWriteOutOfSpace) }
        #expect(throws: (any Error).self) { try full.send(cut, of: hike.id) }
        #expect(try sent.states.isEmpty)
        try sent.send(cut, of: hike.id)
        let sender = HikeSender(hikes: hikes, sent: full, box: box)
        #expect(await sender.run { true } == .notNow)
        #expect(box.asked.isEmpty)
        #expect(try sent.states == [hike.id: .waiting])
        // What the app was just writing goes with the next round.
        for name in ["next", "next.new"] { try cut.line.body.write(to: place.appending(path: name)) }
        await run()
        #expect(try files.map(\.lastPathComponent) == [file(of: hike).lastPathComponent])
        #expect(try sent.states == [hike.id: .sent])
    }
}
