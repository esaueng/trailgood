import Foundation
import Testing

@testable import TrailGoodWatch
@testable import TrailKit

/// The app was stopped by something from the iPhone, and is opened again. `OpensAnywayTests` of TrailKit tries it at every place
/// with trails and lists, and the UI tests have the app stop for real.
@MainActor
final class OpensAnywayOnTheWatchTests {
    private typealias Route = TrailKit.Route

    private final class Link: PhoneLink {
        let (isActive, isNear) = (true, true)
        let onTheWay: Set<UUID> = []
        var said: [WatchWord] = []

        func send(_ file: URL, of hike: UUID) {}
        func takeBack(_ hike: UUID) {}
        func tell(_ message: [String: String]) {}
        func wake(at time: Date) {}
        func say(_ word: WatchWord) -> Bool {
            said.append(word)
            return true
        }
    }

    private let published: TestEdition
    private let root = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    private let link = Link()
    private let key: SigningKey

    init() throws {
        published = try TestEdition(daysOld: 0, daysOldInApp: 10)
        key = try #require(SigningKey(id: "test", base64: published.publicKey))
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    private func notes() -> StepNotes { StepNotes(folder: root.appending(path: "Steps"), build: "1") }
    private var left: [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: root.appending(path: "Steps").path)) ?? []).filter {
            $0 != "aside"
        }
    }

    /// The app opens, with whatever an earlier one has left on the disk.
    private func opened(isInFront: Bool = true) async -> WatchModel {
        let notes = notes()
        let library = Library.onWatch(
            root: root.appending(path: "Trails"), bundle: published.inApp, notes: notes, key: key)
        let model = WatchModel(
            root: root.appending(path: "Hikes"), library: library,
            own: OwnListStore(root: root.appending(path: "Own"), notes: notes), link: link)
        model.app(isInFront: isInFront)
        await model.open()
        return model
    }

    private func edition(_ model: WatchModel) throws -> Edition {
        guard case .ready(let edition) = model.state else { throw CancellationError() }
        return edition
    }

    /// As the system has it, with what an iPhone says of it.
    private func comes(to model: WatchModel, _ metadata: (Int) -> Any = { "\($0)" }) throws -> (
        isKept: Bool, number: Int
    ) {
        let file = URL.temporaryDirectory.appending(path: UUID().uuidString)
        let number = try Library.writeParcel(of: published.folder, key: key, to: file)
        return (model.sender.keep(file, [HikeLink.edition: metadata(number)]), number)
    }

    private func wait(for done: () -> Bool) async throws {
        for _ in 0..<100 where !done() { try await Task.sleep(for: .milliseconds(50)) }
        #expect(done())
    }

    // MARK: Trails

    /// After a moment on the screen nothing is noted any more, and the next launch finds nothing.
    @Test func whatIsNewIsWatchedForAMoment() async throws {
        var model = await opened()
        #expect(try comes(to: model).isKept)
        await model.takeTrails()
        #expect(try edition(model).number == comes(to: model).number && left.count == 1)
        try await wait { self.left.isEmpty }
        model = await opened()
        #expect(try !edition(model).closureAge(at: .now).isOld && !model.hasLeftNewerAside)
        // On its way off the screen it doesn't wait.
        #expect(!left.isEmpty)
        model.app(isInFront: false)
        for _ in 0..<20 where !left.isEmpty { try await Task.sleep(for: .milliseconds(20)) }
        #expect(left.isEmpty)
        // It was opened for something in the background, and then the hiker looks.
        model = await opened(isInFront: false)
        try await wait { self.left.isEmpty }
        model.app(isInFront: true)
        try await wait { !self.left.isEmpty }
        try await wait { self.left.isEmpty }
    }

    @Test func itSaysWhatItCouldNotOpen() async throws {
        var model = await opened()
        let (_, number) = try comes(to: model)
        await model.takeTrails()
        // It stops here. The model from before goes on in this test, so its notes are looked at first.
        let stopped = notes()
        #expect(stopped.isAside(.edition(number)))
        model = await opened()
        let old = try edition(model)
        // The age is that of the closures in use, and the iPhone learns why.
        #expect(old.number == number - 1 && old.closureAge(at: .now).isOld && model.hasLeftNewerAside)
        #expect(link.said.last?.trails.edition == old.number && link.said.last?.aside.editions == [number])
        let context = try #require(link.said.last?.context)
        #expect(PropertyListSerialization.propertyList(context, isValidFor: .binary))
        #expect(AsideWord(message: context[HikeLink.aside] as? [String: Any]).editions == [number])
        // An older iPhone app finds what it knows.
        #expect(EditionWord(context)?.edition == old.number)
        #expect(try !comes(to: model).isKept)
        await model.takeTrails()
        #expect(try edition(model).number == old.number)
    }

    /// An older iPhone app only says that there are trails in it.
    @Test func aFileFromAnOlderIPhoneAppIsTakenToo() async throws {
        let model = await opened()
        let (isKept, number) = try comes(to: model) { _ in true }
        await model.takeTrails()
        #expect(try isKept && edition(model).number == number)
    }

    /// What is on the watch and not unpacked yet is taken in before a hike begins. If that stops the app, the next hike begins
    /// without it.
    @Test func aHikeBeginsWithoutWhatStoppedTheApp() async throws {
        let model = await opened()
        try await wait { self.left.isEmpty }
        let (isKept, number) = try comes(to: model)
        let parcels = root.appending(path: "Trails/parcels")
        let file = try #require(FileManager.default.contentsOfDirectory(atPath: parcels.path).first)
        #expect(isKept && file.hasSuffix(".\(number)"))
        _ = notes().begin(.unpack, [.edition(number)])
        let again = await opened()
        let hike = try #require(edition(again).outline("cedar-run-nature-trail"))
        await again.begin(hike)
        #expect(try again.session != nil && edition(again).number == number - 1)
        #expect(try FileManager.default.contentsOfDirectory(atPath: parcels.path).isEmpty)
        again.discard()
    }

    // MARK: Routes

    @Test func aRouteThatStoppedTheAppTakesNoOtherAlong() async throws {
        let model = await opened()
        let edition = try edition(model)
        let hike = try #require(await edition.hike("cedar-run-nature-trail"))
        let line = hike.lines.max { $0.count < $1.count } ?? []
        let (bad, good) = (Route(name: "Bad", savedAt: 1, line: line), Route(name: "Good", savedAt: 2, line: line))
        let own = OwnListStore(root: root.appending(path: "Own"), notes: notes())
        try own.keep(OwnList(routes: [bad, good]), number: 1)
        await model.takeTrails()
        try await wait { self.left.isEmpty }
        // The name of the thing is found the way the app does it: it is stopped while it looks at the route.
        let looking = Task { await model.own.look(at: bad, in: edition) }
        var note: String?
        while note == nil {
            await Task.yield()
            note = left.first.flatMap {
                try? String(contentsOf: root.appending(path: "Steps/\($0)"), encoding: .utf8)
            }
            if model.own.glance(at: bad, in: edition) != nil { break }
        }
        await looking.value
        let text = try #require(note)
        try text.write(to: root.appending(path: "Steps/9-1"), atomically: true, encoding: .utf8)
        let again = await opened()
        for route in [bad, good] { await again.own.look(at: route, in: try self.edition(again)) }
        let glance = try #require(again.own.glance(at: bad, in: edition))
        #expect(glance.notice.brief == "Can’t check this route" && glance.starts.isEmpty)
        #expect(again.own.glance(at: good, in: edition)?.notice.brief != "Can’t check this route")
        let (closed, open) = (await again.own.plan(bad, in: edition), await again.own.plan(good, in: edition))
        #expect(!closed.isReady && open.isReady)
        #expect(again.own.list.routes.count == 2)
    }

    // MARK: Words

    @Test func wordsThatStoppedTheAppAreTakenBack() async throws {
        let defaults = try #require(UserDefaults(suiteName: "aside-tests"))
        defaults.removePersistentDomain(forName: "aside-tests")
        func sender() -> TrailGoodWatch.HikeSender {
            let library = Library.onWatch(root: root.appending(path: "T"), bundle: nil, notes: notes(), key: key)
            return TrailGoodWatch.HikeSender(
                store: HikeStore(root: root.appending(path: "Hikes")), trails: library,
                own: OwnListStore(root: root.appending(path: "Own")), link: link, defaults: defaults)
        }
        let (slow, fast) = (PersonalPace.rule.set(byHand: 0.8), PersonalPace.rule.set(byHand: 1.6))
        var now = sender()
        // The first two are taken without trouble.
        for pace in [slow, slow] { now.take(try #require(now.hear(HikeLink.context(pace)))) }
        #expect(now.pace == slow && left.isEmpty)
        // It is read, and taken, and then the app stops.
        let heard = try #require(now.hear(HikeLink.context(fast)))
        now.take((heard.word, heard.name, nil))
        #expect(now.pace == fast && left.count == 1)
        now = sender()
        #expect(now.pace == slow && left.isEmpty)
        // However often the iPhone says it.
        for _ in 0..<20 { #expect(now.hear(HikeLink.context(fast)) == nil) }
        // Anything else is heard.
        let other = PersonalPace.rule.set(byHand: 1.2)
        now.take(try #require(now.hear(HikeLink.context(other))))
        #expect(now.pace == other && sender().pace == other)
    }

    // MARK: Hikes

    private func cutOff(by side: HikeSide) async throws -> HikeRecording {
        let edition = try await Library.onWatch(root: root.appending(path: "X"), bundle: published.inApp, key: key)
            .open(isHiking: false)
        let hike = try #require(try await edition.hike("cedar-run-nature-trail"))
        var recording = HikeRecording(
            hike: hike, startedAt: Date.now.timeIntervalSince1970 - 100, edition: edition.number)
        recording.beginStretch(by: side, after: 0)
        try HikeStore(root: root.appending(path: "Hikes")).save(recording)
        return recording
    }

    private func stop(at thing: StepNotes.Thing) { _ = notes().begin(.follow, [thing], needsTwo: true) }

    /// A hike of the iPhone goes on there. When it has stopped the watch app twice, the hiker is asked first.
    @Test func aHikeFromTheIPhoneIsAskedAboutAfterTwoTimes() async throws {
        let recording = try await cutOff(by: .phone)
        let thing = StepNotes.Thing(.hike, recording.id.uuidString)
        stop(at: thing)
        let once = await opened()
        #expect(once.session?.id == recording.id && once.forgotten == nil)
        try await wait { self.left.isEmpty }
        stop(at: thing)
        stop(at: thing)
        let twice = await opened()
        #expect(twice.session == nil && twice.forgotten?.id == recording.id)
        #expect(HikeStore(root: root.appending(path: "Hikes")).all().count == 1)
        await twice.goOn(with: recording)
        #expect(twice.session?.id == recording.id)
        twice.discard()
    }

    /// Whatever has stopped the app, a hike that the watch records goes on.
    @Test func aHikeOfTheWatchAlwaysGoesOn() async throws {
        let recording = try await cutOff(by: .watch)
        for _ in 0..<3 { stop(at: .init(.hike, recording.id.uuidString)) }
        let model = await opened()
        #expect(model.session?.id == recording.id && model.forgotten == nil)
        model.discard()
    }
}
