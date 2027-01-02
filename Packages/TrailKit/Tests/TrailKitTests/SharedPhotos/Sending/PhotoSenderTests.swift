import CryptoKit
import Foundation
import Synchronization
import Testing

@testable import TrailKit

/// The service in memory, for one account, which does wrong whatever a test wants.
final class FakeSentPhotoBox: SentPhotoBox {
    struct State {
        var photos: [PhotoForOthers] = []
        var agreed: [Int] = []
        var standing: [PhotoStanding.One]? = []
        var gone: [PhotoForOthers.ID] = []
        /// What happens to the next requests, in order. Nil when one goes well.
        var problems: [SentPhotoProblem?] = []
        var losesAnswers = false
        var isBlocked = false
        var session = "session"
        var asked: [String] = []
    }
    let state = Mutex(State())
    let onSend = Mutex<(@Sendable () async -> Void)?>(nil)
    var asked: [String] { state.withLock(\.asked) }
    var ids: [PhotoForOthers.ID] { state.withLock { $0.photos.map(\.id) } }

    private func ask<Answer>(
        _ what: String, _ session: String, _ answer: (inout State) -> Result<Answer, SentPhotoProblem>
    ) throws(SentPhotoProblem) -> Answer {
        try state.withLock { state -> Result<Answer, SentPhotoProblem> in
            state.asked.append(what)
            if !state.problems.isEmpty, let problem = state.problems.removeFirst() { return .failure(problem) }
            return session == state.session ? answer(&state) : .failure(.signIn)
        }.get()
    }

    func send(_ photo: PhotoForOthers, asked: Int, as session: String) async throws(SentPhotoProblem) {
        await onSend.withLock { $0 }?()
        if Task.isCancelled { throw .notNow }
        try ask("send", session) { state -> Result<Void, SentPhotoProblem> in
            if state.gone.contains(photo.id) { return .failure(.refused) }
            if !state.photos.contains(where: { $0.id == photo.id }) {
                state.photos.append(photo)
                state.agreed.append(asked)
                state.standing?.append(.init(id: photo.id, state: "waiting"))
            }
            return state.losesAnswers ? .failure(.notNow) : .success(())
        }
    }
    func takeBack(_ id: PhotoForOthers.ID, as session: String) async throws(SentPhotoProblem) {
        try ask("take-back", session) { state -> Result<Void, SentPhotoProblem> in
            state.photos.removeAll { $0.id == id }
            state.standing?.removeAll { $0.id == id }
            state.gone.append(id)
            return .success(())
        }
    }
    func standing(as session: String) async throws(SentPhotoProblem) -> PhotoStanding {
        try ask("standing", session) { .success(PhotoStanding(blocked: $0.isBlocked, photos: $0.standing)) }
    }
    func say(_ state: String, _ reason: String? = nil, of id: PhotoForOthers.ID) {
        self.state.withLock {
            for index in $0.standing?.indices ?? 0..<0 where $0.standing?[index].id == id {
                $0.standing?[index] = .init(id: id, state: state, reason: reason)
            }
        }
    }
}

struct PhotoSenderTests {
    private let folder: URL
    private let sent: SentPhotos
    private let box = FakeSentPhotoBox()
    private let safe = FakeSafe()
    private let sender: PhotoSender

    init() throws {
        folder = try temporaryFolder().appending(path: "SentPhotos", directoryHint: .isDirectory)
        sent = SentPhotos(folder: folder, asked: 1)
        sender = PhotoSender(sent: sent, box: box, safe: safe)
        try sent.agree()
    }

    private func offer(of photo: UUID = UUID(), hike: UUID = UUID(), _ byte: UInt8 = 1) -> SentPhotos.Offer {
        SentPhotos.Offer(
            PhotoForOthers(trail: "aspen-trail", at: at(0, 0), month: "2026-12", picture: Data([byte, 2, 3])),
            small: Data([byte]), of: photo, hike: hike)
    }
    @discardableResult
    private func run(_ asks: Bool = false, _ mayConnect: Bool = true) async -> SentPhotoProblem? {
        await sender.run(asksHowTheyStand: asks) { mayConnect }
    }
    private var states: [SentPhotos.State] { get throws { try sent.entries.map(\.state) } }
    private var files: Set<String> {
        Set((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
    }

    @Test func nothingGoesWithoutAYes() async throws {
        let folder = try temporaryFolder().appending(path: "New")
        let new = SentPhotos(folder: folder, asked: 1)
        #expect(try !new.isAgreed)
        #expect(throws: SentPhotos.Problem.notAgreed) { try new.send([offer()]) }
        try new.agree()
        #expect(try new.isAgreed && new.send([offer()]) == 1)
        // Another text: it asks again, and what still waits doesn't go by the old yes.
        let later = SentPhotos(folder: folder, asked: 2)
        #expect(try !later.isAgreed)
        #expect(throws: SentPhotos.Problem.notAgreed) { try later.send([offer()]) }
        let sender = PhotoSender(sent: later, box: box, safe: safe)
        #expect(await sender.run { true } == nil)
        #expect(try later.entries.map(\.state) == [.notTaken(.ask)] && box.asked.isEmpty)
        // Not even when they say yes to the new one: each goes by the yes that it was sent with.
        try later.agree()
        await sender.run { true }
        #expect(box.asked.isEmpty)
    }

    @Test func sendsEachOnceAndInOrder() async throws {
        let (offers, hike) = ((1...3).map { offer(UInt8($0)) }, UUID())
        #expect(await run() == nil && box.asked.isEmpty)
        #expect(try sent.send(offers) == 3 && states == [.sending, .sending, .sending])
        #expect(files.count == 7)
        #expect(await run() == nil)
        #expect(box.ids == offers.map(\.photo.id) && box.state.withLock(\.agreed) == [1, 1, 1])
        #expect(box.state.withLock(\.photos) == offers.map(\.photo))
        #expect(try states == [.waiting, .waiting, .waiting] && !sent.isWaiting())
        // The large ones aren't kept.
        #expect(files == Set(["sent.json"] + offers.map { "\($0.photo.id)-small.jpg" }))
        // The same photo isn't taken twice, whatever new ID it has.
        #expect(try sent.send([offer(of: offers[0].of, hike: hike)]) == 0)
        await run()
        #expect(box.asked == ["send", "send", "send"])
        let values = try folder.resourceValues(forKeys: [.isExcludedFromBackupKey])
        #expect(values.isExcludedFromBackup == true)
    }

    @Test(arguments: [SentPhotoProblem.noConnection, .notNow])
    func waitsForAConnectionAndTheEndOfAHike(problem: SentPhotoProblem) async throws {
        try sent.send([offer(), offer()])
        #expect(await run(true, false) == nil && box.asked.isEmpty)
        box.state.withLock { $0.problems = [nil, problem] }
        #expect(await run() == problem)
        #expect(try states == [.waiting, .sending])
        // The app was closed.
        let again = PhotoSender(sent: SentPhotos(folder: folder, asked: 1), box: box, safe: safe)
        #expect(await again.run { true } == nil)
        #expect(try states == [.waiting, .waiting] && box.ids.count == 2)
    }

    @Test func aLostAnswerDoesNoHarm() async throws {
        try sent.send([offer()])
        box.state.withLock { $0.losesAnswers = true }
        #expect(await run() == .notNow)
        box.state.withLock { $0.losesAnswers = false }
        #expect(await run() == nil)
        #expect(try states == [.waiting] && box.ids.count == 1)
    }

    @Test func saysWhatBecameOfThem() async throws {
        let offers = (1...4).map { offer(UInt8($0)) }
        try sent.send(offers)
        await run()
        box.say("published", of: offers[0].photo.id)
        box.say("refused", "person", of: offers[1].photo.id)
        box.say("hidden", of: offers[2].photo.id)
        box.state.withLock { $0.standing?[3] = .init(id: "other", state: "later") }
        #expect(await run(true) == nil)
        let entries = try sent.entries
        #expect(entries.map(\.state) == [.published, .refused("person"), .hidden, .waiting])
        #expect(entries[3].id == "other" && entries[3].photo == nil)
        // Nothing stays of the one that the service doesn't have.
        #expect(!files.contains("\(offers[3].photo.id)-small.jpg"))
        // One from another iPhone can be taken back here too.
        try sent.takeBack("other")
        await run()
        #expect(try sent.entries.count == 3 && box.state.withLock(\.gone) == ["other"])
    }

    /// While photos are switched off there, it says nothing about them.
    @Test func noWordAboutPhotosIsNotThatTheyAreGone() async throws {
        try sent.send([offer()])
        await run()
        box.state.withLock { $0.standing = nil }
        #expect(await run(true) == nil)
        #expect(try states == [.waiting])
        box.state.withLock { $0.standing = [] }
        await run(true)
        #expect(try sent.entries.isEmpty)
    }

    @Test func oneThatTheServiceDoesNotTakeStopsNoOther() async throws {
        let photo = UUID()
        try sent.send([offer(of: photo), offer()])
        box.state.withLock { $0.problems = [.refused] }
        #expect(await run() == nil)
        #expect(try states == [.notTaken(.other), .waiting])
        #expect(try sent.send([offer(of: photo)]) == 1)
        await run()
        #expect(try states == [.waiting, .waiting] && box.state.withLock(\.gone).isEmpty)
    }

    /// Each of them is a megabyte, and it would say the same to all.
    @Test(arguments: [(SentPhotoProblem.tooMany, SentPhotos.Trouble.tooMany), (.blocked, .blocked), (.ask, .ask)])
    func theOthersStayHereToo(problem: SentPhotoProblem, trouble: SentPhotos.Trouble) async throws {
        try sent.send([offer(), offer(), offer()])
        box.state.withLock { $0.problems = [nil, problem] }
        #expect(await run() == nil)
        #expect(try states == [.waiting, .notTaken(trouble), .notTaken(trouble)])
        #expect(box.asked.count == 2)
        // It asks again when the yes wasn't for what holds now.
        #expect(try sent.isAgreed == (problem != .ask))
    }

    @Test func takesBackWhatIsThere() async throws {
        let (offer, photo) = (offer(), UUID())
        try sent.send([offer, self.offer(of: photo)])
        await run()
        try sent.takeBack(offer.photo.id)
        box.state.withLock { $0.problems = [.noConnection] }
        #expect(await run() == .noConnection)
        #expect(try states == [.takingBack, .waiting] && sent.isWaiting())
        #expect(await run() == nil)
        #expect(try states == [.waiting] && box.state.withLock(\.gone) == [offer.photo.id])
        #expect(!files.contains("\(offer.photo.id)-small.jpg"))
    }

    @Test func whatNeverLeftIsJustForgotten() async throws {
        let offer = offer()
        try sent.send([offer])
        box.state.withLock { $0.problems = [.noConnection] }
        await run()
        try sent.takeBack(offer.photo.id)
        #expect(try sent.entries.isEmpty)
        #expect(files == ["sent.json"])
        await run()
        #expect(box.asked == ["send"])
    }

    /// Whatever became of it, nothing stays there that the hiker took back.
    @Test(arguments: [nil, SentPhotoProblem.notNow, .tooMany, .noConnection])
    func takesBackWhatIsJustOnItsWay(problem: SentPhotoProblem?) async throws {
        let offer = offer()
        try sent.send([offer])
        box.state.withLock { $0.problems = [problem] }
        box.onSend.withLock { onSend in onSend = { [sent] in try? sent.takeBack(offer.photo.id) } }
        await run()
        await run()
        #expect(try sent.entries.isEmpty)
        #expect(box.state.withLock { $0.photos.isEmpty && $0.gone == [offer.photo.id] })
    }

    @Test func aRefusedOneMakesRoomForABetterOne() async throws {
        let (offer, photo) = (offer(), UUID())
        try sent.send([SentPhotos.Offer(offer.photo, small: nil, of: photo, hike: UUID())])
        await run()
        box.say("refused", "person", of: offer.photo.id)
        await run(true)
        let better = self.offer(of: photo)
        #expect(try sent.send([better]) == 1)
        await run()
        #expect(box.ids == [better.photo.id] && box.state.withLock(\.gone) == [offer.photo.id])
        // First what goes: that makes room.
        #expect(box.asked.suffix(2) == ["take-back", "send"])
    }

    @Test func aDeletedHikeOrPhotoTakesThemBack() async throws {
        let (hike, photo) = (UUID(), UUID())
        try sent.send([offer(hike: hike), offer(hike: hike), offer(of: photo), offer()])
        await run()
        try sent.forget(photo: photo)
        try sent.forget { $0 == hike }
        #expect(try states == [.takingBack, .takingBack, .takingBack, .waiting])
        // Not even which hike and photo it was stays.
        #expect(try sent.entries.prefix(3).allSatisfy { $0.hike == nil && $0.photo == nil })
        await run()
        #expect(try sent.entries.count == 1 && box.ids.count == 1)
    }

    @Test func waitsForANewSignIn() async throws {
        try sent.send([offer(), offer()])
        await run()
        try sent.takeBack(try sent.entries[0].id)
        box.state.withLock { $0.session = "another" }
        #expect(await run() == .signIn && safe.session == nil)
        let count = box.asked.count
        #expect(await run(true) == .signIn && box.asked.count == count)
        try safe.keep("another")
        #expect(await run() == nil)
        #expect(try states == [.waiting] && box.ids.count == 1)
    }

    @Test func aBlockedAccountIsToldSo() async throws {
        try sent.send([offer()])
        box.state.withLock { ($0.isBlocked, $0.problems) = (true, [.blocked]) }
        await run(true)
        #expect(try states == [.notTaken(.blocked)])
    }

    /// A hike begins in the middle of it.
    @Test(.timeLimit(.minutes(1))) func aHikeThatBeginsStopsIt() async throws {
        try sent.send([offer(), offer()])
        let (began, hasBegun) = AsyncStream.makeStream(of: Void.self)
        box.onSend.withLock {
            $0 = {
                hasBegun.yield()
                try? await Task.sleep(for: .seconds(20))
            }
        }
        async let problem = sender.run { true }
        for await _ in began { break }
        sender.stop()
        #expect(await problem == nil)
        #expect(try states == [.sending, .sending] && box.asked.isEmpty)
        box.onSend.withLock { $0 = nil }
        await run()
        #expect(try states == [.waiting, .waiting])
    }

    @Test func theAccountTakesThemAlong() async throws {
        try sent.send([offer(), offer()])
        #expect(try await sender.deleting("me") { 7 } == 7)
        #expect(try sent.entries.isEmpty && !sent.isAgreed && files == ["sent.json"])
        await run(true)
        #expect(box.asked == ["standing"])
    }

    /// It may be deleted or not. What waits isn't sent, and what may be there is taken back.
    @Test func whatStillWaitsIsNotSentAfterADeletion() async throws {
        let offers = (1...3).map { offer(UInt8($0)) }
        try sent.send(offers)
        // One is there, one may be, one never left.
        box.state.withLock { $0.problems = [nil, .notNow] }
        await run()
        await #expect(throws: SentPhotoProblem.notNow) {
            try await sender.deleting("me") { throw SentPhotoProblem.notNow }
        }
        #expect(try states == [.waiting, .takingBack, .notTaken(.leaving)])
        await run()
        #expect(box.ids == [offers[0].photo.id] && box.state.withLock(\.gone) == [offers[1].photo.id])
        #expect(try sent.isAgreed)
    }

    // MARK: Another Apple Account

    /// From here on the hiker is signed in with this one, and the service only knows what that one has sent.
    private func signIn(_ account: String, knows ids: [PhotoForOthers.ID] = []) throws {
        try safe.keep(account, of: account)
        box.state.withLock { ($0.session, $0.standing) = (account, ids.map { .init(id: $0, state: "published") }) }
    }

    @Test func anotherAccountTakesNothingAway() async throws {
        let (mine, photo) = (offer(), UUID())
        try sent.send([mine, offer(of: photo)])
        await run()
        try signIn("other", knows: ["theirs"])
        #expect(await run(true) == nil)
        // It says nothing of them, and that isn't that they are gone.
        #expect(try states == [.waiting, .waiting, .published])
        #expect(try sent.entries.map { $0.isOfAnother(than: "other") } == [true, true, false])

        // Taking one back waits for the account that it was sent with, and nothing else waits for that.
        try sent.takeBack(mine.photo.id)
        try sent.forget(photo: photo)
        try sent.takeBack("theirs")
        #expect(await run(true) == nil)
        #expect(box.state.withLock(\.gone) == ["theirs"])
        #expect(try states == [.takingBack, .takingBack])
        #expect(try sent.isWaiting() && !sent.isWaiting(as: safe.session))
        try signIn("me", knows: [mine.photo.id])
        #expect(await run() == nil)
        #expect(try sent.entries.isEmpty && box.ids.isEmpty)
    }

    /// Neither is what may be there sent once more as somebody else's, nor does what never left wait for the old account.
    @Test func whatWaitsGoesWithTheRightAccount() async throws {
        let (unsent, offers) = (offer(), (1...3).map { offer(UInt8($0)) })
        try sent.send([unsent])
        box.state.withLock { $0.problems = [.noConnection] }
        await run()
        try signIn("other")
        #expect(await run() == nil && box.ids == [unsent.photo.id])
        try sent.takeBack(unsent.photo.id)
        await run()

        try signIn("me")
        try sent.send(offers)
        box.state.withLock { $0.problems = [.notNow] }
        #expect(await run() == .notNow)
        try signIn("other")
        #expect(await run() == nil)
        #expect(box.ids == [offers[1].photo.id, offers[2].photo.id])
        #expect(try states == [.sending, .waiting, .waiting])
        // Nor does a word about the other one change it.
        box.state.withLock { $0.isBlocked = true }
        await run(true)
        #expect(try states == [.sending, .waiting, .waiting])
        try signIn("me")
        await run()
        #expect(try states == [.waiting, .waiting, .waiting] && box.ids.count == 3)
    }

    @Test(arguments: [true, false]) func deletingAnotherAccountLeavesTheseThere(works: Bool) async throws {
        let offers = (1...3).map { offer(UInt8($0)) }
        try sent.send(Array(offers[..<2]))
        box.state.withLock { $0.problems = [nil, .notNow] }
        await run()
        try sent.send([offers[2]])
        struct Trouble: Error {}
        _ = try? await sender.deleting("other") { if !works { throw Trouble() } }
        #expect(try states == [.waiting, .sending] + (works ? [] : [.notTaken(.leaving)]))
        #expect(try sent.isAgreed != works)
    }

    /// Signed in before that was kept. Nobody could tell later with which account it was sent.
    @Test func asksToSignInWhenItDoesNotKnowTheAccount() async throws {
        try safe.keep("session", of: nil)
        #expect(await run(true) == nil && box.asked.isEmpty && safe.session != nil)
        try sent.send([offer()])
        #expect(await run() == .signIn && box.asked.isEmpty && safe.session == nil)
    }

    // MARK: A damaged file

    private var list: URL { folder.appending(path: "sent.json") }
    private func damage() throws { try Data("{".utf8).write(to: list) }

    /// Nobody can tell any more which ones the hiker has deleted or taken back before. None of them may stay.
    @Test func takesAllBackWhenTheListIsDamaged() async throws {
        let offers = (1...2).map { offer(UInt8($0)) }
        try sent.send(offers)
        await run()
        #expect(try sent.loss == nil && !sent.isWaiting())
        // Without a connection, so it still waits when the list is damaged.
        try sent.takeBack(offers[0].photo.id)
        try damage()
        sent.tidy()
        #expect(files == ["sent.json"])
        #expect(try sent.entries.isEmpty && !sent.isAgreed && sent.isWaiting(as: safe.session))

        // What is sent after that is known, and stays. It waits until the service has said what there is.
        let new = offer(3)
        try sent.agree()
        try sent.send([new])
        box.state.withLock { $0.problems = [.noConnection] }
        #expect(await run() == .noConnection)
        #expect(try states == [.sending] && box.ids.count == 2)
        // Switched off it says nothing, and that isn't an answer.
        let standing = box.state.withLock { state in
            defer { state.standing = nil }
            return state.standing
        }
        await run()
        #expect(try states == [.waiting] && sent.isWaiting(as: safe.session) && box.ids.count == 3)
        box.state.withLock { $0.standing = standing.map { $0 + [.init(id: new.photo.id, state: "waiting")] } }
        // It can't take them back at once, and doesn't forget that.
        box.state.withLock { $0.problems = [nil, .noConnection] }
        #expect(await run() == .noConnection)
        #expect(try states == [.waiting, .takingBack, .takingBack] && box.ids.count == 3)
        #expect(await run() == nil)
        #expect(try box.ids == [new.photo.id] && sent.entries.map(\.photo) == [new.of] && !sent.isWaiting())
        // That was it. What another iPhone sends later is left alone.
        box.state.withLock { $0.standing?.append(.init(id: "other", state: "published")) }
        await run(true)
        #expect(try states == [.waiting, .published] && !sent.isWaiting())
    }

    /// It can take no new ones for a while, and still take photos back.
    @Test func aNewOneThatCannotGoDoesNotKeepTheOthersThere() async throws {
        let old = offer()
        try sent.send([old])
        await run()
        try damage()
        try sent.agree()
        try sent.send([offer(2)])
        box.state.withLock { $0.problems = [nil, nil, .notNow] }
        #expect(await run() == .notNow)
        #expect(
            try box.asked.suffix(3) == ["standing", "take-back", "send"] && box.ids.isEmpty && states == [.sending])
        #expect(await run() == nil)
        #expect(try states == [.waiting] && !sent.isWaiting())
    }

    /// The answer for one account says nothing about those of another.
    @Test(arguments: [true, false]) func takesAllBackOfEachAccount(deletesTheOther: Bool) async throws {
        let one = offer()
        try sent.send([one])
        await run()
        try damage()
        try sent.forget(photo: one.of)
        try signIn("other")
        if deletesTheOther { try await sender.deleting("other") {} } else { #expect(await run() == nil) }
        #expect(try box.ids == [one.photo.id] && !sent.isWaiting(as: safe.session))
        #expect(try sent.loss?.isOpen(for: "me") == true && sent.loss?.isOpen(for: nil) == false)
        try signIn("me", knows: [one.photo.id])
        #expect(try sent.isWaiting(as: safe.session))
        #expect(await run() == nil)
        #expect(try box.ids.isEmpty && sent.entries.isEmpty && !sent.isWaiting(as: safe.session))
    }

    private struct Sealed: Codable {
        var list: Data
        var hash: String
    }

    /// Only a newer TrailGood could have written that, or a mistake in this one. That takes nothing back.
    @Test func aWholeListThatItDoesNotUnderstandIsNotDamaged() async throws {
        try sent.send([offer()])
        await run()
        let before = try Data(contentsOf: list)
        let new = Data(#"{"entries":7}"#.utf8)
        try JSONEncoder().encode(Sealed(list: new, hash: SHA256.hash(data: new).hex)).write(to: list)
        #expect(throws: DecodingError.self) { try sent.loss }
        #expect(await run(true) == .notNow)
        try before.write(to: list)
        #expect(try states == [.waiting] && sent.loss == nil && box.ids.count == 1)
    }

    /// Also when it can still be read and only says something else.
    @Test(arguments: ["takingBack", "aspen-trail", "me"]) func noDamageGoesUnnoticed(word: String) async throws {
        let one = offer()
        try sent.send([one])
        await run()
        try sent.takeBack(one.photo.id)
        var sealed = try JSONDecoder().decode(Sealed.self, from: Data(contentsOf: list))
        let text = try #require(String(data: sealed.list, encoding: .utf8))
        sealed.list = Data(text.replacing("\"\(word)\"", with: "\"published\"").utf8)
        #expect(sealed.list != Data(text.utf8))
        try JSONEncoder().encode(sealed).write(to: list)
        #expect(try sent.entries.isEmpty && sent.loss?.isOpen(for: "me") == true)
        #expect(await run() == nil)
        #expect(try box.ids.isEmpty && sent.entries.isEmpty && !sent.isWaiting())
    }

    @Test func aDamagedListWaitsForTheSignIn() async throws {
        try sent.send([offer()])
        await run()
        try damage()
        try safe.keep(nil)
        #expect(await run() == .signIn)
        #expect(try sent.isWaiting() && box.ids.count == 1)
        try signIn("me")
        #expect(await run() == nil)
        #expect(try !sent.isWaiting())
    }

    // MARK: The files

    @Test func aFullDiskSendsNothingAndKeepsNothing() throws {
        struct Full: Error {}
        let count = Mutex(0)
        var full = sent
        full.disk.willWrite = {
            try count.withLock {
                $0 += 1
                if $0 > 2 { throw Full() }
            }
        }
        #expect(throws: Full.self) { try full.send([offer(), offer()]) }
        #expect(try sent.entries.isEmpty && files == ["sent.json"])
    }

    @Test func tidiesWhatIsLeftOver() throws {
        try sent.send([offer()])
        let before = files
        for name in ["abc.jpg", "abc-small.jpg", "sent.json.new"] {
            try Data([1]).write(to: folder.appending(path: name))
        }
        sent.tidy()
        #expect(files == before)
    }

    @Test func leavesTheFileAloneWhenItCannotBeReadNow() async throws {
        try sent.send([offer()])
        let file = folder.appending(path: "sent.json")
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: file.path)
        #expect(throws: (any Error).self) { try sent.entries }
        #expect(throws: (any Error).self) { try sent.agree() }
        #expect(await run() == .notNow)
        sent.tidy()
        #expect(files.count == 3)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        #expect(await run() == nil)
        #expect(try states == [.waiting])
    }

    @Test(arguments: [
        SentPhotos.State.sending, .waiting, .published, .hidden, .refused("new word"), .notTaken(.tooMany), .takingBack,
    ])
    func eachStateIsReadAsItWasWritten(state: SentPhotos.State) throws {
        let entry = SentPhotos.Entry(
            id: "a", hike: UUID(), photo: UUID(), trail: "t", at: at(0, 0), state: state, mayBeThere: true,
            account: "me")
        #expect(try JSONDecoder().decode(SentPhotos.Entry.self, from: JSONEncoder().encode(entry)) == entry)
    }
}
