import Foundation
import Testing

import enum WaterKit.Gzip

@testable import TrailKit

private func made(_ name: String, savedAt: Double = 0, _ line: [Coordinate] = west) -> Route {
    Route(name: name, savedAt: savedAt, line: line)
}

private func copy(of file: URL) throws -> URL {
    let copy = try temporaryFolder().appending(path: "copy")
    try FileManager.default.copyItem(at: file, to: copy)
    return copy
}

/// The routes and stars of an iPhone.
private struct Own: Sendable {
    let folder: URL
    var routes: RouteStore { RouteStore(root: folder.appending(path: "Routes")) }
    var favorites: Favorites { Favorites(folder: folder) }

    init() throws { folder = try temporaryFolder() }

    func list() throws -> OwnList { try OwnList(routes: routes, favorites: favorites) }

    /// So that what is in it can't be read, as before a phone is unlocked for the first time.
    func lock(_ path: String, _ isLocked: Bool) throws {
        let url = folder.appending(path: path)
        try FileManager.default.setAttributes([.posixPermissions: isLocked ? 0 : 0o700], ofItemAtPath: url.path)
    }
}

/// Changes something about a list in its file, but not the seal.
private func breakSeal(of file: URL, _ change: [String: Any]) throws {
    let read = try PropertyListSerialization.propertyList(from: Data(contentsOf: file), format: nil)
    var parcel = try #require(read as? [String: Any])
    parcel["word"] = try #require(parcel["word"] as? [String: Any]).merging(change) { $1 }
    try PropertyListSerialization.data(fromPropertyList: parcel, format: .binary, options: 0).write(to: file)
}

struct OwnParcelTests {
    @Test func everythingArrivesAsItWas() throws {
        // One that was walked has places with more digits than the trails.
        let walked = Route(
            name: "Mine", savedAt: 5, line: [at(0.123456, 1), at(80.98765, 3), at(200, 4)], walkedOn: UUID())
        let list = OwnList(
            routes: [walked, made("Näme \"one\"")],
            favorites: [.route(walked.id), .trail("a/b"), .route(UUID()), .trail("gone")])
        let parcel = try OwnParcel(number: 7, list)
        let file = try temporaryFolder().appending(path: "parcel")
        try parcel.write(to: file)
        let read = try OwnParcel(contentsOf: file)
        #expect(try read.list() == list)
        #expect(read.word == parcel.word && read.word.number == 7)
        // The same list is the same each time, and any other isn't.
        #expect(try OwnParcel(list).word.state == parcel.word.state)
        var other = list
        other.favorites.swapAt(0, 1)
        #expect(try OwnParcel(other).word.state != parcel.word.state)
        other = list
        other.routes[1].name = "Two"
        #expect(try OwnParcel(other).word.state != parcel.word.state)
        #expect(try OwnParcel(OwnList()).word.state.isEmpty)
    }

    @Test func whatHasNoStarIsAmongTheOthers() {
        let (one, two) = (made("One"), made("Two"))
        let list = OwnList(routes: [one, two], favorites: [.trail("a"), .route(two.id)])
        #expect(list.otherRoutes == [one] && list.route(two.id) == two && list.route(UUID()) == nil)
    }

    /// Files as only a damaged or a newer app would write them.
    private func parcel(_ change: (inout [String: Any]) throws -> Void) throws -> OwnParcel {
        let list = OwnList(routes: [made("One"), made("Two"), made("Three")], favorites: [.trail("a"), .trail("b")])
        let text = try Gzip.decompress(OwnParcel(list).contents)
        var object = try #require(try JSONSerialization.jsonObject(with: text) as? [String: Any])
        try change(&object)
        let changed = try JSONSerialization.data(withJSONObject: object)
        var parcel = try OwnParcel(number: 1, list)
        (parcel.contents, parcel.word.state) = (try Gzip.compress(changed), "")
        return parcel
    }

    @Test func aBadEntryDoesNotTakeTheOthersAlong() throws {
        for change: (inout [String: Any]) -> Void in [
            { $0["line"] = "AAAA" }, { $0["line"] = 5 }, { $0["route"] = nil },
            { $0["line"] = PackedLines.pack([[at(0, 0)]]).base64EncodedString() },
            { $0["line"] = PackedLines.pack([]).base64EncodedString() },
            { $0["line"] = PackedLines.pack([[.init(latitude: 91, longitude: 0), at(0, 0)]]).base64EncodedString() },
            { $0["line"] = PackedLines.pack([[.init(latitude: .nan, longitude: 0), at(0, 0)]]).base64EncodedString() },
            {
                var route = $0["route"] as! [String: Any]
                route["version"] = Route.version + 1
                $0["route"] = route
            },
        ] {
            let parcel = try parcel {
                var routes = $0["routes"] as! [[String: Any]]
                change(&routes[1])
                $0["routes"] = routes
            }
            #expect(try parcel.list().routes.map(\.name) == ["One", "Three"])
            #expect(try parcel.list().favorites.count == 2)
        }
        let stars = try parcel { $0["favorites"] = [["trail": "a"], ["peak": 3], 7, ["trail": "a"], ["route": "x"]] }
        #expect(try stars.list().favorites == [.trail("a")] && stars.list().routes.count == 3)
        // Twice the same route, and something that a newer app has added.
        let twice = try parcel {
            $0["routes"] = ($0["routes"] as! [Any]) + ($0["routes"] as! [Any])
            $0["later"] = [1]
        }
        #expect(try twice.list().routes.count == 3)
    }
}

struct OwnListReadingTests {
    /// The list of routes on the phone leaves out what can't be read. On the watch that would look as if it were deleted.
    @Test func aLockedPhoneIsNotAnEmptyOne() throws {
        let own = try Own()
        #expect(try own.list().isEmpty)
        let route = made("One")
        try own.routes.save(route)
        try own.favorites.add(.route(route.id))
        #expect(try own.list() == OwnList(routes: [route], favorites: [.route(route.id)]))
        for path in ["Routes", "Routes/\(route.id.uuidString).json", "trails.json"] {
            try own.lock(path, true)
            #expect(throws: (any Error).self, "\(path)") { try own.list() }
            try own.lock(path, false)
        }
        // What is damaged isn't on the phone's list either, and doesn't hold up the others.
        try Data("{".utf8).write(to: own.routes.root.appending(path: "\(UUID().uuidString).json"))
        #expect(try own.list().routes == [route] && own.routes.all() == [route])
    }
}

struct OwnListStoreTests {
    private let store: OwnListStore

    init() throws { store = OwnListStore(root: try temporaryFolder().appending(path: "Own")) }

    private func come(_ number: Int64, _ names: String..., disk: Disk = Disk()) throws {
        var store = store
        store.disk = disk
        let file = try temporaryFolder().appending(path: "parcel")
        try OwnParcel(number: number, OwnList(routes: names.map { made($0) })).write(to: file)
        try store.keep(parcel: file)
    }

    private func names() throws -> [String] { try store.held().list.routes.map(\.name) }

    private var waiting: Int { Disk().contents(of: store.root.appending(path: "new")).count }

    @Test func theNewestWinsInWhateverOrderTheyCome() throws {
        #expect(try store.held().word == OwnWord() && store.held().list.isEmpty)
        try come(2, "Two")
        // Nothing changes before someone says so, such as in the middle of a hike.
        #expect(try names().isEmpty)
        store.takeNew()
        #expect(try names() == ["Two"] && store.held().word.number == 2)
        for number: Int64 in [1, 5, 3, 4] { try come(number, "\(number)") }
        store.takeNew()
        #expect(try names() == ["5"] && waiting == 0)
        try come(4, "4")
        store.takeNew()
        #expect(try names() == ["5"] && waiting == 0)
        // Everything was deleted.
        try come(6)
        store.takeNew()
        #expect(try names().isEmpty && store.held().word == OwnWord(state: "", number: 6))
        #expect(try store.root.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
    }

    @Test func aDamagedOrNewerFileLeavesTheListAlone() throws {
        try come(1, "One")
        store.takeNew()
        var damaged = try OwnParcel(number: 9, OwnList(routes: [made("Nine")]))
        damaged.contents[damaged.contents.count / 2] ^= 1
        var newer = try OwnParcel(number: 9, OwnList(routes: [made("Nine")]))
        newer.version = 2
        var wrong = newer
        (wrong.version, wrong.word.state) = (1, "00")
        let folder = try temporaryFolder()
        for (i, parcel) in [damaged, newer, wrong].enumerated() {
            try parcel.write(to: folder.appending(path: "\(i)"))
            try store.keep(parcel: folder.appending(path: "\(i)"))
        }
        try Data("nonsense".utf8).write(to: folder.appending(path: "text"))
        try store.keep(parcel: folder.appending(path: "text"))
        // No newer one would come after these two, and the third looks like an empty list.
        let changes: [[String: Any]] = [["number": Int64.max], ["number": Int64(1) << 53], ["state": ""]]
        for (i, change) in changes.enumerated() {
            let file = folder.appending(path: "changed \(i)")
            try OwnParcel(number: 9, OwnList(routes: [made("Nine")])).write(to: file)
            try breakSeal(of: file, change)
            #expect(throws: OwnParcel.Problem.damaged) { try OwnParcel(contentsOf: file) }
            try store.keep(parcel: file)
        }
        // Together with a good one, which counts.
        try come(2, "Two")
        store.takeNew()
        #expect(try names() == ["Two"] && waiting == 0)
        // One that is damaged where it is kept is asked for again.
        try Data("nonsense".utf8).write(to: store.root.appending(path: "list"))
        #expect(try store.held().word == OwnWord())
        try come(3, "Three")
        store.takeNew()
        #expect(try names() == ["Three"])
        // So is one whose number is.
        try breakSeal(of: store.root.appending(path: "list"), ["number": Int64.max])
        #expect(try store.held().word == OwnWord())
        try come(4, "Four")
        store.takeNew()
        #expect(try names() == ["Four"])
    }

    @Test func aFullWatchKeepsItsListAndTriesAgain() throws {
        try come(1, "One")
        store.takeNew()
        // No room to even keep it. The iPhone sends it again later.
        #expect(throws: (any Error).self) { try come(2, "Two", disk: Phone.fullDisk(after: 0)) }
        store.takeNew()
        #expect(try names() == ["One"])
        try come(2, "Two")
        var full = store
        full.disk.willWrite = { throw POSIXError(.ENOSPC) }
        full.takeNew()
        #expect(try names() == ["One"] && waiting == 1)
        store.takeNew()
        #expect(try names() == ["Two"] && waiting == 0)
    }

    @Test func aListThatCanNotBeReadNowIsNotAnEmptyOne() throws {
        try come(1, "One")
        store.takeNew()
        try come(2, "Two")
        let file = store.root.appending(path: "list").path
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: file)
        #expect(throws: (any Error).self) { try store.held() }
        store.takeNew()
        #expect(waiting == 1)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file)
        #expect(try names() == ["One"])
        store.takeNew()
        #expect(try names() == ["Two"])
    }
}

/// A watch and the system between it and the iPhone.
@MainActor
private final class Watch: OwnListEnd {
    var folder: URL?
    var ownWord: OwnWord?
    var aside = AsideWord()
    var onTheWay: [URL] = []
    var sent = 0
    var store: OwnListStore

    init() throws {
        folder = try temporaryFolder()
        store = OwnListStore(root: try temporaryFolder())
    }

    func say() throws { ownWord = try store.held().word }
    func send(ownList: URL, state: String) {
        onTheWay.append(ownList)
        sent += 1
    }
    func takeBackOwnLists() { onTheWay = [] }

    /// The last list arrives, as a copy that the system has made.
    func arrive(from sender: OwnListSender) async throws {
        let last = onTheWay.popLast()
        let file = try #require(last)
        try? store.keep(parcel: copy(of: file))
        await sender.isDone(with: file, hasFailed: false)
    }

    /// The same, and the watch uses it.
    func receive(from sender: OwnListSender) async throws {
        try await arrive(from: sender)
        store.takeNew()
        try say()
        await sender.look()
    }

    var names: [String] { (try? store.held().list.routes.map(\.name)) ?? [] }
    var filesOfThePhone: [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder?.path ?? "")) ?? []).sorted()
    }
}

@MainActor
struct OwnListSenderTests {
    private final class Clock { var now = Date(timeIntervalSince1970: 1_800_000_000) }
    private let own: Own
    private let watch: Watch
    private let sender: OwnListSender
    private let clock = Clock()

    init() throws {
        (own, watch) = (try Own(), try Watch())
        let (own, clock) = (own, clock)
        sender = OwnListSender(link: watch, now: { clock.now }, read: { try own.list() })
        try watch.say()
    }

    private func save(_ route: Route) async throws {
        try own.routes.save(route)
        await sender.listHasChanged()
    }

    @Test func everyChangeReachesTheWatchOnce() async throws {
        await sender.listHasChanged()
        // Nothing to say about nothing.
        #expect(watch.sent == 0 && sender.isThere == true)
        var (one, two) = (made("One", savedAt: 1), made("Two", savedAt: 2))
        try await save(one)
        #expect(watch.sent == 1 && sender.isThere == false)
        try await watch.receive(from: sender)
        #expect(watch.names == ["One"] && sender.isThere == true && watch.filesOfThePhone.isEmpty)
        for _ in 0..<3 {
            await sender.look()
            await sender.listHasChanged()
        }
        #expect(watch.sent == 1)
        // A new one, a new name, another line, a star, and one that goes.
        try await save(two)
        try await watch.receive(from: sender)
        #expect(watch.names == ["Two", "One"])
        one.name = "Uno"
        try await save(one)
        try await watch.receive(from: sender)
        #expect(watch.names == ["Two", "Uno"])
        two.line = north
        try await save(two)
        try await watch.receive(from: sender)
        #expect(try watch.store.held().list.routes[0].line == north)
        try own.favorites.add(.route(one.id))
        try own.favorites.add(.trail("a"))
        await sender.listHasChanged()
        try await watch.receive(from: sender)
        #expect(try Set(watch.store.held().list.favorites) == [.trail("a"), .route(one.id)])
        for route in [one, two] { try own.routes.delete(route) }
        await sender.listHasChanged()
        try await watch.receive(from: sender)
        #expect(watch.names.isEmpty && watch.sent == 6 && watch.filesOfThePhone.isEmpty)
        // A clock that was set back.
        clock.now -= 86_400 * 400
        try await save(one)
        try await watch.receive(from: sender)
        #expect(watch.names == ["Uno"])
        // The app is opened anew.
        let own = own
        let again = OwnListSender(link: watch) { try own.list() }
        await again.look()
        #expect(watch.sent == 7 && again.isThere == true)
    }

    @Test func onlyTheNewestIsOnItsWay() async throws {
        let one = made("One")
        try await save(one)
        try await save(made("Two"))
        #expect(watch.sent == 2 && watch.onTheWay.count == 1 && watch.filesOfThePhone.count == 2)
        // Both are gone again before anything has arrived.
        for route in own.routes.all() { try own.routes.delete(route) }
        await sender.listHasChanged()
        #expect(watch.onTheWay.isEmpty && watch.filesOfThePhone.isEmpty && watch.sent == 2)
        try await save(one)
        #expect(watch.onTheWay.count == 1)
    }

    /// Two at the same time, such as when the app opens and the watch says something.
    @Test func nothingIsSentTwice() async throws {
        try own.routes.save(made("One"))
        async let a: Void = sender.listHasChanged()
        async let b: Void = sender.look()
        async let c: Void = sender.listHasChanged()
        async let d: Void = sender.look()
        _ = await (a, b, c, d)
        #expect(watch.sent == 1)
    }

    @Test func aWatchInTheMiddleOfAHikeGetsItOnce() async throws {
        try await save(made("One"))
        // It keeps it, and says nothing before the hike is over.
        try await watch.arrive(from: sender)
        for _ in 0..<3 { await sender.look() }
        clock.now += 86_399
        await sender.look()
        #expect(watch.sent == 1 && watch.names.isEmpty)
        watch.store.takeNew()
        try watch.say()
        await sender.look()
        #expect(watch.sent == 1 && watch.names == ["One"])
    }

    @Test func aFullWatchGetsItAgainAfterADay() async throws {
        try await save(made("One"))
        watch.store.disk.willWrite = { throw POSIXError(.ENOSPC) }
        try await watch.receive(from: sender)
        #expect(watch.sent == 1 && watch.names.isEmpty)
        watch.store.disk = Disk()
        clock.now += 86_400
        await sender.look()
        try await watch.receive(from: sender)
        #expect(watch.sent == 2 && watch.names == ["One"])
    }

    @Test func oneThatFailsIsSentAgainMoreAndMoreRarely() async throws {
        try await save(made("One"))
        func fail() async throws {
            let last = watch.onTheWay.popLast()
            await sender.isDone(with: try #require(last), hasFailed: true)
        }
        try await fail()
        #expect(watch.sent == 2)
        for (sent, wait) in [(2, 60.0), (3, 300), (4, 3600)] {
            try await fail()
            await sender.look()
            clock.now += wait - 1
            await sender.look()
            #expect(watch.sent == sent && watch.filesOfThePhone == ["own.json"])
            clock.now += 1
            await sender.look()
            #expect(watch.sent == sent + 1)
        }
        // A change doesn't wait.
        try await fail()
        try await save(made("Two"))
        #expect(watch.sent == 6)
    }

    /// The app there was never opened, or is one that knows nothing of a list and throws it away.
    @Test func aWatchThatSaysNothingGetsItOnceAndAgainWhenItSpeaks() async throws {
        watch.ownWord = nil
        await sender.listHasChanged()
        #expect(watch.sent == 0 && sender.isThere == nil)
        try await save(made("One"))
        let last = watch.onTheWay.popLast()
        await sender.isDone(with: try #require(last), hasFailed: false)
        clock.now += 86_400 * 30
        for _ in 0..<3 { await sender.look() }
        #expect(watch.sent == 1)
        // It was updated.
        try watch.say()
        await sender.look()
        #expect(watch.sent == 2)
        try await watch.receive(from: sender)
        #expect(watch.names == ["One"] && watch.sent == 2)
    }

    @Test func aWatchWithoutTheAppOrAnotherOneGetsWhatItNeeds() async throws {
        let folder = watch.folder
        watch.folder = nil
        try await save(made("One"))
        #expect(watch.sent == 0 && sender.isThere == nil)
        watch.folder = folder
        await sender.look()
        #expect(watch.sent == 1)
        watch.folder = try temporaryFolder()
        await sender.look()
        #expect(watch.sent == 2)
    }

    @Test func aPhoneThatCanNotReadItsRoutesSendsNothing() async throws {
        try await save(made("One"))
        try await watch.receive(from: sender)
        try own.lock("Routes", true)
        await sender.listHasChanged()
        #expect(watch.sent == 1 && sender.isThere == nil)
        try own.lock("Routes", false)
        await sender.look()
        #expect(watch.sent == 1 && sender.isThere == true)
    }

    @Test func aPhoneThatCanNotNoteWhatItSendsSendsNothing() async throws {
        watch.folder = URL(filePath: "/dev/null/none")
        try await save(made("One"))
        #expect(watch.sent == 0)
    }

    /// As if it was sent already.
    private func note(_ word: OwnWord, isHandedOver: Bool = true) throws -> URL {
        var sent = OwnListSender.Sent(
            word: word, file: HikeOutbox.Sent("old.own", at: clock.now.timeIntervalSince1970, after: nil))
        sent.isHandedOver = isHandedOver
        let file = try #require(watch.folder).appending(path: "own.json")
        try JSONEncoder().encode(sent).write(to: file)
        return file
    }

    @Test func oneThatWasCutOffIsSentAnew() async throws {
        let route = made("One")
        try own.routes.save(route)
        _ = try note(OwnParcel(number: 1, OwnList(routes: [route])).word, isHandedOver: false)
        await sender.look()
        #expect(watch.sent == 1)
    }

    /// The next one would be too large for any number, and the app would stop each time it opens.
    @Test func aDamagedNumberDoesNotStopThePhone() async throws {
        try own.routes.save(made("One"))
        let file = try note(OwnWord(state: "ab", number: 5))
        var text = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        var word = try #require(text["word"] as? [String: Any])
        word["number"] = Int64.max
        text["word"] = word
        try JSONSerialization.data(withJSONObject: text).write(to: file)
        await sender.look()
        try await watch.receive(from: sender)
        #expect(watch.sent == 1 && watch.names == ["One"])
        #expect(watch.ownWord?.number == Int64(clock.now.timeIntervalSince1970 * 1000))
    }

    /// The watch gets every list, but not in this order, and the clock of the iPhone stands still or was set back.
    @Test(arguments: [0, -86_400.0]) func anOlderListThatComesLateStaysOut(clockMovesBy seconds: Double) async throws {
        try await save(made("Start", savedAt: 0))
        try await watch.receive(from: sender)
        var copies: [URL] = []
        for (i, name) in ["One", "Two", "Three"].enumerated() {
            clock.now += seconds
            try await save(made(name, savedAt: Double(i + 1)))
            copies.append(try copy(of: #require(watch.onTheWay.last)))
        }
        try watch.store.keep(parcel: copies[2])
        watch.store.takeNew()
        #expect(watch.names == ["Three", "Two", "One", "Start"])
        for file in copies[..<2] { try watch.store.keep(parcel: file) }
        watch.store.takeNew()
        #expect(watch.names == ["Three", "Two", "One", "Start"])
        try watch.say()
        await sender.look()
        #expect(sender.isThere == true)
    }

    @Test func theWordOfTheWatchCanBeSent() throws {
        let word = OwnWord(state: "ab", number: 1_800_000_000_000)
        // Neither a Mac nor a simulator has the 32-bit `Int` of many watches, where this number would stop the app.
        let parcel = try OwnParcel(OwnList())
        #expect(type(of: word.number) == Int64.self && type(of: parcel.word.number) == Int64.self)
        #expect(OwnWord(word.message) == word)
        #expect(PropertyListSerialization.propertyList(word.message, isValidFor: .binary))
        #expect(OwnWord([:]) == nil && OwnWord(["state": 1, "number": 2]) == nil)
        // A damaged one says nothing.
        for (key, value) in [("number", Int64.max), ("number", -1), ("state", "ac"), ("seal", "")] as [(String, Any)] {
            #expect(OwnWord(word.message.merging([key: value]) { $1 }) == nil)
        }
        #expect(OwnWord(["state": "ab", "number": word.number]) == nil)
    }
}
