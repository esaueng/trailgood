import Foundation
import HealthKit
import Testing
import TrailKit
import UserNotifications

@testable import TrailGoodWatch

/// Finished hikes on their way to the iPhone, with a stand-in for WatchConnectivity.
@MainActor
struct SenderTests {
    private final class Link: PhoneLink {
        var isActive = true
        var isNear = false
        var onTheWay: Set<UUID> = []
        var sent: [(hike: UUID, file: String)] = []
        var told: [[String: String]] = []
        var wakes: [Date] = []
        var said: [WatchWord] = []
        func send(_ file: URL, of hike: UUID) {
            onTheWay.insert(hike)
            sent.append((hike, file.lastPathComponent))
            try? FileManager.default.removeItem(at: file)
        }
        func takeBack(_ hike: UUID) { onTheWay.remove(hike) }
        func tell(_ message: [String: String]) { told.append(message) }
        func say(_ word: WatchWord) -> Bool {
            if isActive { said.append(word) }
            return isActive
        }
        func wake(at time: Date) { wakes.append(time) }
    }

    private let directory: TestFolder
    private let store: HikeStore
    private let link = Link()
    private let library: Library
    private let own: OwnListStore
    // The package has one too, for hikes that help the map.
    private let sender: TrailGoodWatch.HikeSender

    init() throws {
        let directory = TestFolder()
        self.directory = directory
        store = HikeStore(root: directory.url.appending(path: "Hikes", directoryHint: .isDirectory))
        library = .inTheApp(root: directory.url.appending(path: "Trails", directoryHint: .isDirectory))
        own = OwnListStore(root: directory.url.appending(path: "Own", directoryHint: .isDirectory))
        let defaults = try #require(UserDefaults(suiteName: "sender-tests"))
        defaults.removePersistentDomain(forName: "sender-tests")
        sender = TrailGoodWatch.HikeSender(store: store, trails: library, own: own, link: link, defaults: defaults)
    }

    /// Ended a minute ago.
    private func finishedHike() throws -> HikeRecording {
        let now = Date.now.timeIntervalSince1970
        // As the first version of the watch app wrote it.
        let written =
            #"{"id": "\#(UUID())", "hikeID": "cedar-run-nature-trail", "hikeName": "Cedar", "startedAt": \#(now - 1000)}"#
        var recording = try JSONDecoder().decode(HikeRecording.self, from: Data(written.utf8))
        (recording.endedAt, recording.distance) = (now - 60, 900)
        try store.save(recording)
        return recording
    }

    /// It stays after the app is closed, and nothing the iPhone could send may break it.
    @Test func knowsThePaceTheIPhoneHasLearned() {
        #expect(sender.pace == .rule)
        let pace = PersonalPace.rule.set(byHand: 0.9)
        #expect(HikeLink.pace(in: HikeLink.context(pace)) == pace)
        sender.take(pace: pace)
        #expect(sender.pace == pace)
        #expect(HikeLink.pace(in: [:]) == nil && HikeLink.pace(in: [HikeLink.pace: "fast"]) == nil)
        #expect(HikeLink.pace(in: [HikeLink.pace: Data("[]".utf8)]) == .rule)
    }

    /// It reads the same numbers as the iPhone. A word from an older app there leaves them as they are.
    @Test func readsTheNumbersOfTheIPhone() throws {
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        let units = Setting<UnitChoice>("units", in: defaults) {
            UnitChoice(length: .miles, temperature: .fahrenheit)
        }
        let sender = TrailGoodWatch.HikeSender(
            store: store, trails: library, own: own, link: link, defaults: defaults, units: units)
        let chosen = UnitChoice(length: .kilometers, pace: .speed, temperature: .celsius)
        sender.take(HikeLink.Word(HikeLink.Word(units: chosen).context))
        #expect(units.value == chosen && sender.pace == .rule)
        sender.take(HikeLink.Word(HikeLink.context(.rule.set(byHand: 0.9))))
        #expect(units.value == chosen && sender.pace != .rule)
    }

    /// The newest counts, wherever it was picked.
    @Test func takesTheHikeScreenOfTheIPhone() throws {
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        let screen = Setting<HikeScreenPick>("hikeScreen", in: defaults) { HikeScreenPick(.ring, at: 0) }
        let sender = TrailGoodWatch.HikeSender(
            store: store, trails: library, own: own, link: link, defaults: defaults, screen: screen)
        // From an older iPhone app.
        sender.take(HikeLink.Word(HikeLink.context(.rule)))
        #expect(!screen.isChosen)
        sender.take(HikeLink.Word(HikeLink.Word(screen: HikeScreenPick(.map, at: 100)).context))
        #expect(screen.value.screen == .map)
        screen.pick(.number, at: 200)
        sender.take(HikeLink.Word(screen: HikeScreenPick(.map, at: 100)))
        #expect(screen.value.screen == .number)
    }

    /// The watch says it beside its trails, in the words the iPhone reads.
    @Test func saysItsHikeScreen() throws {
        let trails = try #require(EditionWord(["edition": 7, "files": ["a"]]))
        #expect(HikeLink.Word(WatchWord(trails: trails, own: nil).context).screen == nil)
        let pick = HikeScreenPick(.number, at: 300)
        let context = WatchWord(trails: trails, own: nil, screen: pick).context
        #expect(HikeLink.Word(context).screen == pick)
        #expect(EditionWord(context)?.edition == trails.edition)
    }

    /// The system gives up on the last file, or has brought it to the iPhone.
    private func finish(hasFailed: Bool) throws {
        let last = try #require(link.sent.last)
        link.onTheWay.remove(last.hike)
        sender.isDone(with: last.file, of: last.hike, hasFailed: hasFailed)
    }

    @Test func aHikeThatFailsIsSentAgainWithoutTheAppBeingOpened() throws {
        let hike = try finishedHike()
        sender.send()
        #expect(link.sent.map(\.hike) == [hike.id])
        // The system has it now, and needs no help.
        #expect(link.wakes.isEmpty)
        try finish(hasFailed: true)
        #expect(link.sent.count == 2)
        #expect(link.wakes.isEmpty)
        // Not over and over.
        try finish(hasFailed: true)
        #expect(link.sent.count == 2)
        #expect(abs(try #require(link.wakes.last).timeIntervalSinceNow - 60) < 5)
        for _ in 0..<5 { sender.send() }
        #expect(link.sent.count == 2)
    }

    /// Such as on a full iPhone, which can't save the hike.
    @Test func aHikeThatArrivesWithoutAnAnswerIsLookedAtAgain() throws {
        let hike = try finishedHike()
        sender.send()
        try finish(hasFailed: false)
        #expect(link.sent.map(\.hike) == [hike.id])
        #expect(abs(try #require(link.wakes.last).timeIntervalSinceNow - 3600) < 5)
        #expect(store.all().count == 1)
    }

    /// watchOS wakes the app for an answer after a crash, and the trails aren't open yet.
    @Test func aHikeThatMayHaveAWorkoutIsHeldFromTheStart() throws {
        let (unsure, sure) = (try finishedHike(), try finishedHike())
        #expect(try store.note(workoutOfWatch: UUID(), of: sure.id))
        let model = WatchModel(root: store.root, library: library, link: link, wire: NoPhone())
        model.sender.send()
        #expect(link.sent.map(\.hike) == [sure.id])
        // An answer to an earlier file must not take it from here either.
        model.sender.isSaved(unsure.id, with: nil)
        #expect(Set(store.all().map(\.id)) == [unsure.id, sure.id])
    }

    @Test func nothingWakesTheAppWhileNothingWaits() throws {
        sender.send()
        #expect(link.wakes.isEmpty && link.sent.isEmpty)
        let hike = try finishedHike()
        sender.send()
        link.onTheWay = []
        sender.isSaved(hike.id, with: nil)
        #expect(store.all().isEmpty && sender.waiting == 0)
        link.wakes = []
        sender.send()
        #expect(link.wakes.isEmpty)
    }

    /// The app was cut off while it saved the workout of one hike.
    @Test func onlyTheHikeWhoseWorkoutMayStillComeWaits() throws {
        let (unsure, other) = (try finishedHike(), try finishedHike())
        sender.hold(unsure.id)
        sender.send()
        #expect(link.sent.map(\.hike) == [other.id])
        // It looks again when the time is up, even if Health never answers.
        let limit = try #require(unsure.endedAt) + 3600
        #expect(abs(try #require(link.wakes.last).timeIntervalSince1970 - limit) < 5)
        sender.release(unsure.id)
        #expect(link.sent.map(\.hike) == [other.id, unsure.id])
    }

    @Test func aWorkoutThatComesAfterTheHikeWasSentGoesToTheIPhoneToo() throws {
        let hike = try finishedHike()
        sender.send()
        let workout = UUID()
        #expect(try store.note(workoutOfWatch: workout, of: hike.id))
        // The answer is about the hike without it.
        link.onTheWay = []
        sender.isSaved(hike.id, with: nil)
        #expect(store.all().map(\.id) == [hike.id])
        #expect(link.sent.count == 2)
        sender.isSaved(hike.id, with: workout)
        #expect(store.all().isEmpty)
        // Then a message is enough, and the hike doesn't come back.
        #expect(try !store.note(workoutOfWatch: workout, of: hike.id))
        #expect(store.all().isEmpty)
        sender.tell(workout, of: hike.id)
        #expect(link.told == [["hike": hike.id.uuidString, "workout": workout.uuidString]])
    }

    /// An answer to an earlier file, while Health still has the workout.
    @Test func aHikeIsKeptUntilItsWorkoutIsThere() throws {
        let hike = try finishedHike()
        sender.send()
        sender.hold(hike.id)
        link.onTheWay = []
        sender.isSaved(hike.id, with: nil)
        #expect(store.all().count == 1 && link.sent.count == 1)
        sender.release(hike.id)
        #expect(link.sent.count == 2)
    }
}

/// Another app can end the workout on the trail, and with the wrist down it is too late to ask for anything.
struct PermissionTests {
    @Test func notificationsAreAskedForWithTheWorkoutAllowedToo() {
        #expect(
            WatchModel.unanswered(location: .authorizedWhenInUse, notifications: .notDetermined, health: false)
                == [.notifications])
        // One after the other, and never over the pages of Health.
        #expect(
            WatchModel.unanswered(location: .notDetermined, notifications: .notDetermined, health: true)
                == [.location, .notifications, .health])
    }

    /// Such as when the answer on the iPhone counts here too, or the hiker has said no.
    @Test(arguments: [UNAuthorizationStatus.authorized, .denied, .provisional])
    func nobodyIsAskedTwice(status: UNAuthorizationStatus) {
        #expect(WatchModel.unanswered(location: .authorizedWhenInUse, notifications: status, health: false).isEmpty)
    }

    @Test @MainActor func saysWhenNothingCanWarnWithTheScreenOff() {
        for problem in [WristWorkout.Problem.notAllowed, .stopped, .noAnswer] {
            #expect(problem.text(mayNotify: true).contains("can come late"))
            #expect(problem.text(mayNotify: false).contains("can’t warn you with the screen off"))
        }
    }
}
