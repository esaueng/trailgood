import Foundation
import Testing

@testable import TrailKit

/// A phone, and a watch that takes in what it gets. Its clock only moves when a test says so.
@MainActor
private final class Pair: MapEnd {
    var folder: URL?
    /// What the watch has said. Nil from an app that doesn't know maps.
    var mapWord: MapWord?
    var aside = AsideWord()
    var hasOthers = false
    var onTheWay: [(file: URL, hash: String)] = []
    /// By the region that is in the name on the server.
    private(set) var sent: [String] = []

    let phone: Phone
    private(set) var library: Library
    private(set) var sender: MapSender!
    private(set) var edition: Edition
    /// The version of the app on the phone.
    var app = "1"
    var time = 1_800_000_000.0
    var shelf: MapShelf

    init(_ made: MadeUpEdition) async throws {
        phone = try Phone(made)
        library = phone.library()
        edition = try await library.open(isHiking: false)
        folder = try temporaryFolder()
        shelf = MapShelf(folder: try temporaryFolder().appending(path: "Maps"))
        sender = MapSender(link: self, source: library, app: app) { [unowned self] in
            Date(timeIntervalSince1970: time)
        }
        say()
    }

    private var notes: URL? { folder?.appending(path: "maps.json") }

    func say() { mapWord = shelf.wordNow(for: edition, isOn: sender.isOn) }

    func send(map: URL, hash: String) {
        guard !closesBeforeSending else { return noted = notes.flatMap { try? Data(contentsOf: $0) } }
        onTheWay.append((map, hash))
        sent.append(region(hash))
    }
    func isSending(map hash: String) -> Bool { onTheWay.contains { $0.hash == hash } }
    func takeBack(map hash: String) { onTheWay.removeAll { $0.hash == hash } }
    /// The system has lost all that it had, or has brought it there, and says nothing about it.
    func lose() { onTheWay = [] }
    /// The app is closed right before the system gets what is sent, and what was noted by then is all there is.
    var closesBeforeSending = false
    private var noted: Data?

    func region(_ hash: String) -> String { edition.watchMaps.first { $0.file.sha256 == hash }?.region ?? "?" }

    /// Until nothing comes by itself any more, or the server doesn't answer.
    func settle() async {
        guard phone.server.state.withLock(\.isStuck) else { return await sender.settle() }
        for _ in 0..<60 { try? await Task.sleep(for: .milliseconds(5)) }
    }

    func offer() async {
        sender.offer(edition)
        await settle()
    }

    func look() async {
        sender.look()
        await settle()
    }

    /// The first one arrives, and the watch takes it in.
    func arrive(isTaken: Bool = true) async throws {
        try #require(!onTheWay.isEmpty)
        let (file, hash) = onTheWay.removeFirst()
        if isTaken {
            let copy = try temporaryFolder().appending(path: "copy")
            try FileManager.default.copyItem(at: file, to: copy)
            try shelf.keep(copy, as: hash)
            _ = try await shelf.tidy(for: edition, isOn: true)
        }
        sender.isDone(with: file, hasFailed: false)
        if isTaken { say() }
        await look()
    }

    func fail() async throws {
        try #require(!onTheWay.isEmpty)
        sender.isDone(with: onTheWay.removeFirst().file, hasFailed: true)
        await settle()
    }

    /// The copies that lie on the phone now.
    var copies: Int {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder?.path ?? "")) ?? []).count {
            $0.hasSuffix(".map")
        }
    }

    /// What the server was asked for, in that order.
    var asked: [String] {
        phone.server.state.withLock(\.asked).filter { $0.hasPrefix("watch-") }
            .map { String($0.dropFirst(6).prefix { $0 != "-" }) }
    }

    /// The app is opened anew.
    func reopen() async throws {
        // Nothing of the one before goes on.
        sender.stopFetching()
        try await Task.sleep(for: .milliseconds(20))
        if let noted, let notes { try noted.write(to: notes) }
        (noted, closesBeforeSending) = (nil, false)
        library = phone.library()
        edition = try await library.open(isHiking: false)
        sender = MapSender(link: self, source: library, isOn: sender.isOn, app: app) { [unowned self] in
            Date(timeIntervalSince1970: time)
        }
    }

    /// The same edition with a higher number, or another one.
    func publish(
        _ change: (inout MadeUpEdition) -> Void, payload: (inout [String: Any]) -> Void = { _ in }
    ) async throws {
        let next = try MadeUpEdition.make(change, payload: payload)
        phone.server.set { $0.edition = next }
        guard case .new(let new) = try await library.update() else { throw LibraryProblem.nothing }
        edition = new
    }
}

private let regions = ["a", "b", "c", "d", "e"]

/// Five regions, each with a map for the watch.
private func five(_ edition: inout MadeUpEdition) {
    edition.hikes = Dictionary(uniqueKeysWithValues: regions.map { ($0, ["x\($0)"]) })
    edition.maps = Dictionary(uniqueKeysWithValues: regions.map { ($0, 1) })
    edition.watch = edition.maps
}

private func known(_ state: MapSender.State) -> MapSender.State.Known? {
    if case .known(let known) = state { known } else { nil }
}

@MainActor
struct MapSenderTests {
    // MARK: The whole way

    @Test func allOfTheStateGoesOver() async throws {
        let pair = try await Pair(.make(five))
        await pair.offer()
        #expect(known(pair.sender.state)?.there == 0 && known(pair.sender.state)?.regions == 5)
        while !pair.onTheWay.isEmpty {
            #expect(pair.copies <= 2 && pair.onTheWay.count <= 2)
            try await pair.arrive()
        }
        #expect(pair.sent == regions && pair.asked == regions && pair.copies == 0)
        #expect(known(pair.sender.state)?.isWhole == true && pair.shelf.files.count == 5)
        #expect(known(pair.sender.state)?.bytes == pair.edition.watchMaps.reduce(0) { $0 + $1.file.bytes })
        // However often the phone looks, and whatever it is given again.
        for _ in 0..<3 { await pair.offer() }
        try await pair.reopen()
        await pair.offer()
        #expect(pair.sent.count == 5 && pair.asked.count == 5)
        // It keeps nothing for itself.
        #expect(!pair.phone.files("files").contains { $0.hasSuffix(".pmtiles") } && pair.phone.files("parts").isEmpty)
    }

    /// Neither where the hiker is nor where they hiked can be told from the order. What is here already the server was asked for before.
    @Test func theOrderSaysNothingAboutTheHiker() async throws {
        let maps = try await Pair(.make(five)).edition.watchMaps
        let word = MapWord(wants: Set(maps.map(\.file.sha256)))
        func order(_ here: Set<Region.ID>) -> [Region.ID] {
            var sent: [String: MapSender.Sent] = [:]
            var order: [Region.ID] = []
            while let next = MapSender.next(maps, here: here, for: word, after: sent, now: 1000) {
                order.append(maps.first { $0.file == next }!.region)
                sent[next.sha256] = .init(file: .init("x", at: 1000, after: nil), isHandedOver: true)
            }
            return order
        }
        #expect(order([]) == regions)
        #expect(order(["d", "b"]) == ["b", "d", "a", "c", "e"])
    }

    @Test func onlyOverWiFiWhateverElseIsAllowed() async throws {
        let pair = try await Pair(.make(five))
        pair.phone.server.set { $0.isStuck = true }
        pair.phone.server.set { $0.rule = CellularRule(onlyOnWiFi: false) }
        await pair.offer()
        #expect(pair.phone.server.state.withLock { Array($0.underWay.values) } == [false])
        pair.phone.server.set { $0.isStuck = false }
        await pair.settle()
        #expect(pair.sent == ["a", "b"])
    }

    // MARK: What it waits for

    @Test func nothingGoesOnDuringAHike() async throws {
        let pair = try await Pair(.make(five))
        await pair.offer()
        #expect(pair.onTheWay.count == 2)
        pair.sender.pause = .hike
        await pair.look()
        // What hasn't arrived waits here.
        #expect(pair.onTheWay.isEmpty && pair.copies == 2)
        try await pair.reopen()
        pair.sender.pause = .hike
        for _ in 0..<3 { await pair.offer() }
        #expect(pair.onTheWay.isEmpty && pair.asked == ["a", "b"])
        pair.sender.pause = nil
        await pair.look()
        // And goes there without being fetched again.
        #expect(Set(pair.onTheWay.map { pair.region($0.hash) }) == ["a", "b"] && pair.asked == ["a", "b"])
        try await pair.arrive()
        #expect(pair.asked == ["a", "b", "c"])
    }

    @Test func aMapOnItsWayToThePhoneStopsForAHike() async throws {
        let pair = try await Pair(.make(five))
        pair.phone.server.set { $0.isStuck = true }
        await pair.offer()
        await pair.library.hikeBegan(in: [])
        pair.sender.pause = .hike
        await pair.look()
        pair.phone.server.set { $0.isStuck = false }
        await pair.look()
        #expect(pair.asked.isEmpty && pair.sent.isEmpty)
        await #expect(throws: LibraryProblem.inUse) {
            try await pair.library.getWatchMap(pair.edition.watchMaps[0].file.sha256, to: URL(filePath: "/none"))
        }
        await pair.library.hikeEnded()
        pair.sender.pause = nil
        await pair.look()
        #expect(pair.sent == ["a", "b"])
    }

    @Test func lowPowerModeIsAPauseToo() async throws {
        let pair = try await Pair(.make(five))
        pair.sender.pause = .lowPower
        await pair.offer()
        #expect(pair.asked.isEmpty && known(pair.sender.state)?.regions == 5)
        pair.sender.pause = nil
        await pair.look()
        #expect(pair.sent == ["a", "b"])
    }

    @Test func trailsAndRoutesGoFirst() async throws {
        let pair = try await Pair(.make(five))
        await pair.offer()
        #expect(pair.onTheWay.count == 2)
        pair.hasOthers = true
        await pair.look()
        #expect(pair.onTheWay.isEmpty && pair.copies == 2)
        pair.hasOthers = false
        await pair.look()
        #expect(pair.onTheWay.count == 2 && pair.asked.count == 2)
    }

    /// The hiker waits for those, and nobody for these.
    @Test func theHikersOwnMapsComeFirst() async throws {
        let pair = try await Pair(.make(five))
        pair.phone.server.set { $0.isStuck = true }
        try await pair.library.getMap(of: "e")
        await pair.offer()
        #expect(!pair.phone.server.state.withLock { $0.underWay.keys.contains { $0.hasPrefix(FileFetch.watch) } })
        pair.phone.server.set { $0.isStuck = false }
        while pair.sent.count < 2 { try await Task.sleep(for: .milliseconds(20)) }
        #expect(await pair.library.map(of: "e")?.files != nil)
    }

    /// It is too full, and says so. A smaller one may still fit.
    @Test func aFullWatchGetsNoMore() async throws {
        let pair = try await Pair(
            .make {
                five(&$0)
                $0.watchFiles = ["a": Data(count: 3_000_000), "b": Data(count: 1_500_000), "c": Data(count: 2_500_000)]
                $0.watch = ["a": 1, "b": 1, "c": 1]
            })
        pair.mapWord?.room = 2
        await pair.offer()
        #expect(pair.sent == ["b"] && known(pair.sender.state)?.bytesToFree == nil)
        pair.mapWord?.room = 0
        try await pair.arrive(isTaken: false)
        await pair.look()
        #expect(pair.asked == ["b"])
        // What is said is what has to be free there, also when even that is less than nothing.
        pair.mapWord?.room = -100
        await pair.look()
        #expect(known(pair.sender.state)?.bytesToFree == 101_500_000 && pair.sent == ["b"])
        pair.mapWord?.room = 200
        await pair.look()
        #expect(pair.sent == ["b", "a", "c"] && known(pair.sender.state)?.bytesToFree == nil)
    }

    // MARK: What goes wrong

    /// The watch may be off, or in the middle of a hike. Each time the phone waits longer, and four times are all.
    @Test func theSameIsNotSentOverAndOver() async throws {
        let pair = try await Pair(.make { ($0.watch, $0.number) = (["east": 1], 1) })
        await pair.offer()
        try await pair.arrive(isTaken: false)
        let day = 86_400.0
        for (days, times) in [(0.9, 1), (0.2, 2), (2.8, 2), (0.3, 3)] {
            pair.time += days * day
            for _ in 0..<2 { await pair.look() }
            #expect(pair.sent.count == times, "\(days)")
            if !pair.onTheWay.isEmpty { try await pair.arrive(isTaken: false) }
        }
        // A clock that was set back doesn't hold it up for ever.
        pair.time -= 1000 * day
        await pair.look()
        #expect(pair.sent.count == 4)
        try await pair.arrive()
        pair.time += 1000 * day
        await pair.look()
        #expect(pair.sent.count == 4 && known(pair.sender.state)?.isWhole == true)
    }

    /// Whatever is wrong there, it isn't fetched and sent every week for ever. Only something new is a reason to try again.
    @Test func afterTheFourthTimeItStops() async throws {
        let pair = try await Pair(.make { $0.watch = ["east": 1] })
        pair.mapWord?.room = 100
        /// How often it goes in 100 days, and the watch never says that it has it.
        func goes(_ what: (Pair) async throws -> Void = { _ in }) async throws -> Int {
            try await what(pair)
            let before = (pair.sent.count, pair.asked.count)
            await pair.offer()
            for _ in 0..<100 {
                while !pair.onTheWay.isEmpty { try await pair.arrive(isTaken: false) }
                pair.time += 86_400
                await pair.look()
            }
            #expect(pair.sent.count - before.0 == pair.asked.count - before.1)
            return pair.sent.count - before.0
        }
        #expect(try await goes() == 4)
        let state = try #require(known(pair.sender.state))
        #expect(state.givenUp == 1 && state.there == 0 && state.bytesToFree == nil)
        #expect(try await goes { try await $0.reopen() } == 0)
        #expect(try await goes { $0.mapWord?.room = 90 } == 0)
        #expect(try await goes { $0.mapWord?.room = 110 } == 4)
        #expect(
            try await goes {
                $0.mapWord?.room = 105
                $0.mapWord?.has = ["west": "other"]
            } == 4)
        // Room that comes and goes is nothing new.
        for room in [110, 105, 110] { #expect(try await goes { $0.mapWord?.room = room } == 0) }
        #expect(try await goes { $0.mapWord?.app = "2" } == 4)
        #expect(
            try await goes {
                $0.app = "2"
                try await $0.reopen()
            } == 4)
        // Another watch.
        #expect(try await goes { $0.folder = try temporaryFolder() } == 4)
        // Another map.
        #expect(
            try await goes {
                try await $0.publish { ($0.number, $0.watch) = (2, ["east": 2]) }
                $0.say()
            } == 4)
        #expect(known(pair.sender.state)?.givenUp == 1)
        // The watch has it after all.
        pair.mapWord?.has = ["east": pair.edition.watchMaps[0].file.sha256]
        pair.mapWord?.wants = []
        await pair.look()
        #expect(known(pair.sender.state)?.isWhole == true && known(pair.sender.state)?.givenUp == 0)
    }

    /// The system couldn't bring it there, so the watch had no chance to take it.
    @Test func whatNeverArrivedDoesNotCount() async throws {
        let pair = try await Pair(.make { $0.watch = ["east": 1] })
        await pair.offer()
        for _ in 0..<8 {
            try await pair.fail()
            pair.time += 3601
            await pair.look()
            #expect(known(pair.sender.state)?.givenUp == 0)
        }
        #expect(pair.onTheWay.count == 1 && pair.asked == ["east"])
        // Now it is there, and has all its chances.
        var arrivals = 0
        for _ in 0..<100 {
            while !pair.onTheWay.isEmpty {
                try await pair.arrive(isTaken: false)
                arrivals += 1
            }
            pair.time += 86_400
            await pair.look()
        }
        #expect(arrivals == 4 && known(pair.sender.state)?.givenUp == 1)
    }

    /// The watch is away for long. The system brings each there once it is near, so nothing has to be done for that.
    @Test func whatTheSystemHasIsLeftAlone() async throws {
        let pair = try await Pair(.make(five))
        await pair.offer()
        let files = pair.onTheWay.map(\.file)
        for day in 0..<100 {
            pair.time += 86_400
            if day == 50 {
                try await pair.reopen()
                await pair.offer()
            }
            await pair.look()
        }
        #expect(pair.onTheWay.map(\.file) == files && pair.sent == ["a", "b"] && pair.asked == ["a", "b"])
        let state = try #require(known(pair.sender.state))
        #expect(state.there == 0 && state.givenUp == 0 && state.bytesToFree == nil && pair.copies == 2)
        // Nobody opens the app until it is there. The watch then has as long as ever to say so.
        pair.time += 10 * 86_400
        try await pair.arrive(isTaken: false)
        pair.time += 80_000
        await pair.look()
        #expect(pair.sent == ["a", "b", "c"] && pair.asked == ["a", "b", "c"])
        // It says nothing, so that was the first of four times.
        for _ in 0..<100 {
            while !pair.onTheWay.isEmpty { try await pair.arrive(isTaken: pair.region(pair.onTheWay[0].hash) != "a") }
            pair.time += 86_400
            await pair.look()
        }
        #expect(pair.sent.count { $0 == "a" } == 4 && known(pair.sender.state)?.givenUp == 1)
    }

    /// Also with a hike each day: what the system has lost before that has been sent.
    @Test(arguments: [false, true]) func whatTheSystemLosesGoesFourTimes(hasPauses: Bool) async throws {
        let pair = try await Pair(.make(five))
        await pair.offer()
        for _ in 0..<200 {
            pair.lose()
            if hasPauses {
                pair.sender.pause = .hike
                await pair.look()
                pair.sender.pause = nil
            }
            pair.time += 86_400
            await pair.look()
        }
        // None of them holds up the others, and none had to be fetched again for that.
        #expect(Dictionary(grouping: pair.sent) { $0 }.mapValues(\.count) == ["a": 4, "b": 4, "c": 4, "d": 4, "e": 4])
        #expect(pair.asked == regions && pair.copies == 0 && known(pair.sender.state)?.givenUp == 5)
        // Something is new there, so there are as many chances as at first.
        pair.mapWord?.app = "2"
        await pair.look()
        #expect(pair.sent.count == 22 && pair.asked.count == 7)
    }

    /// It arrived while the app was closed for long. Opened again, the app looks before the system says so.
    @Test func whatArrivedWithoutTheAppIsNotSentAgain() async throws {
        let pair = try await Pair(.make { $0.watch = ["east": 1] })
        await pair.offer()
        let (file, hash) = try #require(pair.onTheWay.first)
        // It can also take a while to know what it still has.
        pair.time += 3 * 86_400
        pair.lose()
        try await pair.reopen()
        await pair.offer()
        pair.onTheWay = [(file, hash)]
        await pair.look()
        pair.lose()
        pair.time += 2 * 86_400
        for _ in 0..<3 {
            try await pair.reopen()
            await pair.offer()
        }
        #expect(pair.sent == ["east"] && pair.asked == ["east"] && pair.copies == 1)
        pair.sender.isDone(with: file, hasFailed: false)
        await pair.settle()
        // The watch has as long as ever to say that it has it.
        pair.time += 80_000
        await pair.look()
        #expect(pair.sent == ["east"] && pair.asked == ["east"] && pair.copies == 0)
        pair.time += 7000
        await pair.look()
        #expect(pair.sent == ["east", "east"])
    }

    /// The system never says what became of it.
    @Test func whatIsMissingForSomeMinutesIsLost() async throws {
        let pair = try await Pair(.make { $0.watch = ["east": 1] })
        await pair.offer()
        for (times, days) in [(1, 1.0), (2, 3), (3, 7)] {
            pair.lose()
            pair.time += days * 86_400
            for seconds in [0.0, 60, 200] {
                pair.time += seconds
                await pair.look()
                #expect(pair.sent.count == times && known(pair.sender.state)?.givenUp == 0)
            }
            pair.time += 60
            await pair.look()
            #expect(pair.sent.count == times + 1)
        }
        #expect(pair.asked == ["east"] && pair.copies == 1)
        // It says so late, and that it failed. So it goes again at once, and that has its own time.
        pair.time += 8 * 86_400
        let (file, _) = try #require(pair.onTheWay.first)
        pair.lose()
        await pair.look()
        // Also of the fourth time nobody knows yet.
        #expect(pair.copies == 1 && known(pair.sender.state)?.givenUp == 0)
        await pair.look()
        #expect(pair.copies == 1 && known(pair.sender.state)?.givenUp == 0)
        pair.sender.isDone(with: file, hasFailed: true)
        await pair.settle()
        #expect(pair.sent.count == 5)
        pair.lose()
        pair.time += 8 * 86_400
        await pair.look()
        #expect(pair.sent.count == 5)
    }

    /// The app is closed right before the fourth time. Else it would say that it was sent four times, and it was three.
    @Test func whatNeverWentDoesNotCount() async throws {
        let pair = try await Pair(.make { $0.watch = ["east": 1] })
        await pair.offer()
        for _ in 0..<2 {
            try await pair.arrive(isTaken: false)
            pair.time += 8 * 86_400
            await pair.look()
        }
        try await pair.arrive(isTaken: false)
        pair.time += 8 * 86_400
        pair.closesBeforeSending = true
        await pair.look()
        #expect(pair.sent.count == 3 && pair.copies == 1)
        try await pair.reopen()
        for _ in 0..<100 {
            await pair.offer()
            while !pair.onTheWay.isEmpty { try await pair.arrive(isTaken: false) }
            #expect(known(pair.sender.state)?.givenUp == 0 || pair.sent.count == 4)
            pair.time += 86_400
        }
        #expect(pair.sent.count == 4 && known(pair.sender.state)?.givenUp == 1)
    }

    /// What is taken back for a hike or for newer trails has never arrived.
    @Test func aPauseDoesNotCount() async throws {
        let pair = try await Pair(.make { $0.watch = ["east": 1] })
        await pair.offer()
        for _ in 0..<10 {
            pair.sender.pause = .hike
            await pair.look()
            #expect(pair.onTheWay.isEmpty && pair.copies == 1)
            pair.sender.pause = nil
            await pair.look()
            #expect(pair.onTheWay.count == 1)
        }
        for _ in 0..<100 {
            while !pair.onTheWay.isEmpty { try await pair.arrive(isTaken: false) }
            pair.time += 86_400
            await pair.look()
        }
        #expect(pair.sent.count == 14 && known(pair.sender.state)?.givenUp == 1)
    }

    /// It is still here, so nothing has to be fetched for that.
    @Test func whatCouldNotBeSentGoesOnceMore() async throws {
        let pair = try await Pair(.make { $0.watch = ["east": 1] })
        await pair.offer()
        try await pair.fail()
        #expect(pair.sent == ["east", "east"])
        try await pair.fail()
        #expect(pair.sent.count == 2)
        pair.time += 61
        await pair.look()
        #expect(pair.sent.count == 3 && pair.asked == ["east"] && pair.copies == 1)
        try await pair.arrive()
        #expect(pair.copies == 0)
        // What isn't from here changes nothing.
        pair.sender.isDone(with: URL(filePath: "/none/x.map"), hasFailed: true)
        await pair.settle()
        #expect(pair.sent.count == 3)
    }

    @Test func oneThatTheServerHasLostDoesNotHoldUpTheRest() async throws {
        let pair = try await Pair(.make(five))
        let name = try #require(pair.edition.watchMaps.first).file.name
        pair.phone.server.set { $0.missing = [name] }
        await pair.offer()
        while !pair.onTheWay.isEmpty { try await pair.arrive() }
        #expect(pair.sent == ["b", "c", "d", "e"] && known(pair.sender.state)?.there == 4)
        #expect(pair.asked.count { $0 == "a" } < 5)
        pair.phone.server.set { $0.missing = [] }
        pair.time += 3601
        await pair.look()
        #expect(pair.sent.last == "a")
    }

    /// What comes damaged is never handed over.
    @Test func theHashOfTheIndexCounts() async throws {
        let pair = try await Pair(.make { $0.watch = ["east": 1] })
        let name = pair.edition.watchMaps[0].file.name
        pair.phone.server.set { $0.damaged = [name: 100] }
        await pair.offer()
        #expect(pair.sent.isEmpty && pair.copies == 0)
        pair.phone.server.set { $0.damaged = [:] }
        pair.time += 3601
        await pair.look()
        #expect(pair.sent == ["east"])
    }

    /// Wherever that was: while it came, while it was to be handed over, and while the system had it.
    @Test func itGoesOnAfterTheAppWasClosed() async throws {
        let pair = try await Pair(.make(five))
        pair.phone.server.set { $0.isStuck = true }
        await pair.offer()
        try await pair.reopen()
        // It stops, and goes on once it is asked for again.
        #expect(pair.phone.server.state.withLock(\.goesOnWith) == [:])
        pair.phone.server.set { $0.isStuck = false }
        await pair.offer()
        #expect(pair.onTheWay.count == 2)
        try await pair.reopen()
        await pair.offer()
        #expect(pair.sent == ["a", "b"])
        while !pair.onTheWay.isEmpty {
            try await pair.arrive()
            try await pair.reopen()
            await pair.offer()
        }
        #expect(pair.sent == regions && pair.copies == 0 && pair.shelf.files.count == 5)
    }

    /// iOS goes on with downloads while the app is closed. When it is opened again with a reason against this one, that stops, and the
    /// hiker's own go on.
    @Test(arguments: ["low power", "hike", "off", "no watch"])
    func whatWentOnWithoutTheAppStops(why: String) async throws {
        let pair = try await Pair(.make(five))
        pair.phone.server.set { $0.isStuck = true }
        await pair.offer()
        try await pair.library.getMap(of: "e")
        func owners(_ keys: [String]) -> Set<String> { Set(keys.map { String($0.prefix { $0 != "-" }) }) }
        while owners(pair.phone.server.state.withLock { Array($0.underWay.keys) }) != [FileFetch.watch, "e"] {
            try await Task.sleep(for: .milliseconds(5))
        }
        // The app is gone, and with it all that it did by itself.
        await pair.library.hikeBegan(in: [])
        try await pair.reopen()
        switch why {
        case "low power": pair.sender.pause = .lowPower
        case "hike": pair.sender.pause = .hike
        case "off": pair.sender.isOn = false
        default: pair.folder = nil
        }
        await pair.offer()
        let (goesOn, stops) = pair.phone.server.state.withLock { ($0.goesOnWith ?? [:], $0.stopsOfUnwaited) }
        #expect(owners(Array(goesOn.keys)) == ["e"] && stops == 0)
        pair.phone.server.set { $0.isStuck = false }
        _ = await pair.library.rest()
        await pair.look()
        #expect(pair.asked.isEmpty && pair.sent.isEmpty)
        #expect(await pair.library.map(of: "e")?.files != nil)
    }

    // MARK: Files of the library

    /// The index is wrong, and signed all the same: what it calls the watch's map is another file of its own.
    @Test func noOtherFileGoesToTheWatch() async throws {
        let pair = try await Pair(.make())
        try await pair.publish {
            ($0.number, $0.length) = (2, 900)
        } payload: { payload in
            var regions = payload["regions"] as! [[String: Any]]
            regions[0]["watch"] = regions[0]["trails"]
            payload["regions"] = regions
        }
        pair.say()
        await pair.offer()
        #expect(pair.sent.isEmpty && pair.sender.state == .notPublished)
        // All of it is still here.
        try await pair.reopen()
        #expect(pair.edition.number == 2)
    }

    /// Files are kept by their hash, so one with its own name can still be the same as another.
    @Test func aMapThatIsHereForTheHikerStays() async throws {
        let made = try MadeUpEdition.make()
        let basemap = try #require(made.files[made.name("basemap-east")])
        let pair = try await Pair(.make { ($0.watch, $0.watchFiles) = (["east": 1], ["east": basemap]) })
        try await pair.library.getMap(of: "east")
        #expect(await pair.library.rest()["east"]?.files != nil)
        await pair.offer()
        #expect(pair.sent == ["east"] && pair.copies == 1)
        try await pair.reopen()
        #expect(await pair.library.map(of: "east")?.files != nil)
    }

    /// It is fetched all the same, so the room for it has to be there.
    @Test func aMapThatIsHereForTheHikerSavesNoRoom() async throws {
        let made = try MadeUpEdition.make()
        let basemap = try #require(made.files[made.name("basemap-east")])
        var phone = try Phone(.make { ($0.watch, $0.watchFiles) = (["east": 1], ["east": basemap]) })
        let before = phone.library()
        _ = try await before.open(isHiking: false)
        try await before.getMap(of: "east")
        #expect(await before.rest()["east"]?.files != nil)
        _ = phone.server.asked()

        let place = try temporaryFolder().appending(path: "map")
        let needed = basemap.count + phone.store.pieceSize + FreeSpace.kept
        phone.free = needed - 1
        let full = phone.library()
        let hash = try #require(try await full.open(isHiking: false).watchMaps.first).file.sha256
        await #expect(throws: LibraryProblem.noSpace(1)) { try await full.getWatchMap(hash, to: place) }
        #expect(phone.server.asked().isEmpty)
        // Nor is there anything of it to wait for when iOS opens the app.
        let start = ContinuousClock.now
        await full.settleWatchMap()
        #expect(ContinuousClock.now - start < .seconds(5))

        phone.free = needed
        let library = phone.library()
        _ = try await library.open(isHiking: false)
        try await library.getWatchMap(hash, to: place)
        #expect(try Data(contentsOf: place) == basemap)
    }

    /// A region can have about any id, and a map with the same bytes as the one for the watch.
    @Test func aRegionCalledWatchKeepsItsPieces() async throws {
        func edition(_ map: Data? = nil) throws -> MadeUpEdition {
            try .make {
                ($0.hikes, $0.maps, $0.watch) = (["watch": ["a"]], ["watch": 1], ["watch": 1])
                $0.watchFiles = map.map { ["watch": $0] } ?? [:]
            }
        }
        let made = try edition()
        let pair = try await Pair(edition(made.files[made.name("basemap-watch")]))
        pair.phone.server.set { $0.isStuck = true }
        await pair.offer()
        try await pair.library.getMap(of: "watch")
        await pair.settle()
        let region = try #require(pair.edition.region("watch"))
        let hash = try #require(region.watch?.sha256)
        let own = "\(FileFetch.watch)-\(hash)"
        #expect(region.basemap.sha256 == hash)
        #expect(
            pair.phone.server.state.withLock { Set($0.underWay.keys) }
                == ["\(own).0", "watch-\(hash).0", "watch-\(region.terrain.sha256).0"])

        // Opened again, only the hiker's go on.
        await pair.library.hikeBegan(in: [])
        try await pair.reopen()
        #expect(
            pair.phone.server.state.withLock { $0.goesOnWith.map { Set($0.keys) } }
                == ["watch-\(hash)", "watch-\(region.terrain.sha256)"])
        pair.phone.server.set { $0.isStuck = false }
        #expect(await pair.library.rest()["watch"]?.files != nil)
        await pair.offer()
        #expect(pair.sent == ["watch"] && pair.phone.files("parts").isEmpty)

        // What has come of one goes without the other.
        for key in [own, "watch-\(hash)"] {
            try Data([1]).write(to: pair.phone.store.parts.appending(path: "\(key).0"))
        }
        let fetch = FileFetch(file: try #require(region.watch), owner: FileFetch.watch, pieceSize: 1000)
        #expect(FileFetch.key(of: URL(filePath: "\(own).0")) == fetch.key)
        try fetch.removeParts(in: pair.phone.store)
        #expect(pair.phone.files("parts") == ["watch-\(hash).0"])
    }

    @Test func noRegionCanBeCalledAsTheOwnerOfThose() throws {
        let made = try MadeUpEdition.make {
            ($0.hikes, $0.maps) = ([FileFetch.watch: ["a"]], [FileFetch.watch: 1])
        }
        #expect(throws: LibraryProblem.damaged(AppIndex.name)) {
            try AppIndex(signed: made.index, keys: [MadeUpEdition.key])
        }
    }

    // MARK: Other watches, other editions, other wishes

    @Test func anOlderWatchAppGetsNone() async throws {
        let pair = try await Pair(.make(five))
        pair.mapWord = nil
        await pair.offer()
        #expect(pair.asked.isEmpty && pair.sent.isEmpty && pair.sender.state == .unknown)
        pair.say()
        await pair.look()
        #expect(pair.sent == ["a", "b"])
        // Another watch has another folder, or there is none any more.
        pair.folder = nil
        await pair.look()
        #expect(pair.sent == ["a", "b"])
    }

    @Test func anEditionWithoutMapsIsAsBefore() async throws {
        let pair = try await Pair(.make())
        await pair.offer()
        #expect(pair.sender.state == .notPublished && pair.asked.isEmpty && pair.sent.isEmpty)
    }

    @Test func aNewerMapReplacesTheOneOnItsWay() async throws {
        let pair = try await Pair(.make { $0.watch = ["east": 1, "west": 1] })
        await pair.offer()
        try await pair.arrive()
        #expect(pair.onTheWay.map { pair.region($0.hash) } == ["west"])
        try await pair.publish { ($0.number, $0.watch) = (2, ["east": 2, "west": 2]) }
        // The watch has only the older trails yet, so it can't want the new maps.
        await pair.offer()
        #expect(pair.onTheWay.isEmpty && pair.asked == ["east", "west"])
        let state = try #require(known(pair.sender.state))
        #expect(state.there == 1 && state.older == 1 && !state.isWhole)
        pair.say()
        await pair.look()
        while !pair.onTheWay.isEmpty { try await pair.arrive() }
        #expect(pair.sent == ["east", "west", "east", "west"] && known(pair.sender.state)?.isWhole == true)
        #expect(pair.shelf.files.count == 2)
    }

    @Test func turnedOffNothingIsLeft() async throws {
        let pair = try await Pair(.make(five))
        await pair.offer()
        #expect(pair.onTheWay.count == 2 && pair.copies == 2)
        pair.sender.isOn = false
        await pair.look()
        #expect(pair.onTheWay.isEmpty && pair.copies == 0)
        pair.say()
        for _ in 0..<2 { await pair.look() }
        #expect(pair.asked.count == 2)
        // Also what was only half here.
        pair.sender.isOn = true
        pair.say()
        pair.phone.server.set { $0.isStuck = true }
        await pair.look()
        pair.sender.isOn = false
        await pair.look()
        #expect(pair.phone.files("parts").isEmpty && !pair.phone.files("").contains("watch.json"))
        pair.phone.server.set { $0.isStuck = false }
        await pair.look()
        #expect(pair.copies == 0 && pair.sent.count == 2)
    }

    @Test func whatHasStoppedTheWatchIsNotSentAgain() async throws {
        let pair = try await Pair(.make { $0.watch = ["east": 1, "west": 1] })
        let east = pair.edition.watchMaps[0].file.sha256
        // Its app was stopped with it, and is opened again.
        let notes = try temporaryFolder()
        _ = StepNotes(folder: notes, build: "1").begin(.takeMap, [.init(.map, east)])
        let shelf = MapShelf(folder: pair.shelf.folder, notes: StepNotes(folder: notes, build: "1"))
        pair.shelf = shelf
        pair.aside = AsideWord(shelf.notes?.aside ?? [])
        pair.say()
        await pair.offer()
        try await pair.arrive()
        for _ in 0..<2 { await pair.look() }
        let state = try #require(known(pair.sender.state))
        #expect(pair.sent == ["west"] && state.there == 1 && state.aside == 1 && state.bytesToFree == nil)
    }

    /// Without room for its note a map would be sent again and again.
    @Test func whatCannotBeNotedIsNotSent() async throws {
        let pair = try await Pair(.make(five))
        pair.folder = URL(filePath: "/dev/null/none")
        await pair.offer()
        #expect(pair.sent.isEmpty && pair.asked.isEmpty)
    }
}
