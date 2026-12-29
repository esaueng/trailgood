import CryptoKit
import Foundation
import Synchronization
import Testing

@testable import TrailKit

/// A watch with an app that has an edition in it, and the system between it and the phone.
@MainActor
private final class Watch: WatchEnd {
    let root: URL
    let bundle: URL
    /// Where the phone keeps what is about this watch.
    var folder: URL?
    var word: EditionWord?
    var aside = AsideWord()
    /// What the phone has sent and hasn't arrived yet.
    var onTheWay: [URL] = []
    var sent = 0
    private(set) var library: Library

    init(_ edition: MadeUpEdition) throws {
        let folder = try temporaryFolder()
        (root, bundle) = (folder.appending(path: "Trails"), folder.appending(path: "App"))
        try edition.write(to: bundle)
        // The app on the watch comes without the coarse map.
        try FileManager.default.removeItem(at: bundle.appending(path: edition.name("overview")))
        self.folder = try temporaryFolder()
        let store = LibraryStore(root: root, bundle: bundle, keys: [MadeUpEdition.key], isOnWatch: true)
        library = Library(store: store, quick: Nowhere(), slow: Nowhere())
    }

    nonisolated func store(_ disk: Disk = Disk()) -> LibraryStore {
        var store = LibraryStore(root: root, bundle: bundle, keys: [MadeUpEdition.key], isOnWatch: true)
        store.disk = disk
        return store
    }

    /// The app is opened anew, and says what it has.
    @discardableResult
    func open(isHiking: Bool = false, disk: Disk = Disk()) async throws -> Edition {
        library = Library(store: store(disk), quick: Nowhere(), slow: Nowhere())
        let edition = try await library.open(isHiking: isHiking)
        await say()
        return edition
    }

    func say() async {
        // During a hike it says nothing, and the phone knows what it said before.
        if let word = await library.word { self.word = word }
    }

    func send(_ parcel: URL, of edition: Int) {
        onTheWay.append(parcel)
        sent += 1
    }

    func takeBack() { onTheWay = [] }

    /// The last parcel arrives, as a copy that the system has made.
    @discardableResult
    func receive(from sender: EditionSender) async throws -> Library.Update {
        let last = onTheWay.popLast()
        let parcel = try #require(last)
        try library.keep(parcel: copy(of: parcel))
        await sender.isDone(with: parcel, hasFailed: false)
        let update = await library.unpackParcels()
        await say()
        await sender.look()
        return update
    }

    func files(_ folder: String) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: root.appending(path: folder).path)) ?? []).sorted()
    }

    var filesForThePhone: [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder?.path ?? "")) ?? []).sorted()
    }
}

private func copy(of file: URL) throws -> URL {
    let copy = try temporaryFolder().appending(path: "copy")
    try FileManager.default.copyItem(at: file, to: copy)
    return copy
}

/// The second edition: only its closures are others.
private func closed(_ number: Int = 2, _ hikes: Set<String> = ["a"]) throws -> MadeUpEdition {
    try .make { ($0.number, $0.closed) = (number, hikes) }
}

/// What a phone that is just opened has.
private func edition(_ edition: MadeUpEdition) async throws -> Edition {
    try await Phone(edition).library().open(isHiking: false)
}

@MainActor
struct EditionTransferTests {
    private let watch: Watch
    private let sender: EditionSender

    init() throws {
        watch = try Watch(.make())
        sender = EditionSender(link: watch)
    }

    // MARK: The whole way

    @Test func newClosuresReachTheWatchOnce() async throws {
        let before = try await watch.open()
        #expect(before.number == 1 && before.overview == nil && before.hikes[0].access.status == .noClosureListed)
        let newer = try closed()
        try await sender.offer(edition(newer))
        // Only the closures: the watch has the rest.
        let parcel = try EditionParcel(#require(watch.onTheWay.first))
        #expect(parcel.files.count == 1 && newer.name("closures").contains(parcel.files[0].prefix(16)))
        // However often the phone looks.
        for _ in 0..<3 { try await sender.offer(edition(newer)) }
        #expect(watch.sent == 1)
        guard case .new(let after) = try await watch.receive(from: sender) else { return #expect(Bool(false)) }
        #expect(after.number == 2 && after.hikes[0].access.status == .closed)
        #expect(try await after.hike("a")?.access.reasons == ["Flooded"])
        try after.check()
        #expect(watch.word?.edition == 2)
        for _ in 0..<3 { await sender.look() }
        #expect(watch.sent == 1 && watch.filesForThePhone == ["sent.json"] && watch.files("parcels").isEmpty)
        // The next time the app opens it is still there, and after an update of the app too.
        #expect(try await watch.open().number == 2)
        try FileManager.default.removeItem(at: watch.bundle)
        #expect(try await watch.open().hikes[0].access.status == .closed)
    }

    /// Of all editions that ever came the watch only keeps what it uses.
    @Test func whatIsNoLongerNeededGoes() async throws {
        try await watch.open()
        for number in 2...6 {
            let hikes: Set<String> = number.isMultiple(of: 2) ? ["a"] : ["b"]
            try await sender.offer(edition(closed(number, hikes)))
            try await watch.receive(from: sender)
        }
        #expect(try await watch.open().number == 6)
        #expect(watch.files("files").count == 5 && watch.files("parts").isEmpty && watch.files("parcels").isEmpty)
        #expect(watch.filesForThePhone == ["sent.json"])
        // A new version of the app that comes with something newer needs none of them.
        try FileManager.default.removeItem(at: watch.bundle)
        try closed(7).write(to: watch.bundle)
        #expect(try await watch.open().number == 7)
        #expect(watch.files("files").isEmpty && !watch.files("").contains("edition.json"))
    }

    @Test func nothingChangesDuringAHike() async throws {
        try await watch.open()
        await watch.library.hikeBegan(in: [])
        try await sender.offer(edition(closed()))
        guard case .waitsForHike = try await watch.receive(from: sender) else { return #expect(Bool(false)) }
        #expect(await watch.library.edition?.number == 1 && watch.files("parcels").count == 1)
        // It isn't sent again meanwhile.
        #expect(watch.sent == 1 && watch.onTheWay.isEmpty)
        // Nor after a crash.
        #expect(try await watch.open(isHiking: true).number == 1)
        guard case .waitsForHike = await watch.library.unpackParcels() else { return #expect(Bool(false)) }
        await watch.library.hikeEnded()
        guard case .new(let edition) = await watch.library.unpackParcels() else { return #expect(Bool(false)) }
        #expect(edition.number == 2 && edition.hikes[0].access.status == .closed)
    }

    /// The watch asks for nothing during a hike, and stops what it is doing for that.
    @Test func aHikeStopsTheUnpacking() async throws {
        try await watch.open()
        try await sender.offer(edition(closed()))
        let last = watch.onTheWay.popLast()
        // Not before the parcel is there.
        let writing = Mutex(true)
        let goOn = DispatchSemaphore(value: 0)
        // Held while it writes the first file.
        var disk = Disk()
        disk.willWrite = {
            let isFirst = writing.withLock { writing in
                defer { writing = true }
                return !writing
            }
            if isFirst { goOn.wait() }
        }
        let library = Library(store: watch.store(disk), quick: Nowhere(), slow: Nowhere())
        _ = try await library.open(isHiking: false)
        try library.keep(parcel: copy(of: #require(last)))
        writing.withLock { $0 = false }
        let update = Task { await library.unpackParcels() }
        while !writing.withLock({ $0 }) { try await Task.sleep(for: .milliseconds(1)) }
        await library.hikeBegan(in: [])
        #expect(await library.word == nil)
        goOn.signal()
        guard case .waitsForHike = await update.value else { return #expect(Bool(false)) }
        #expect(await library.edition?.number == 1 && watch.files("parcels").count == 1)
        await library.hikeEnded()
        guard case .new(let edition) = await library.unpackParcels() else { return #expect(Bool(false)) }
        #expect(edition.number == 2 && watch.files("parcels").isEmpty)
        #expect(await library.word?.edition == 2)
    }

    /// The disk is so full that nothing can change its place. The new edition is there, and used the next time.
    @Test func aDiskThatFillsUpAtTheLastMomentKeepsTheOldOne() async throws {
        try await watch.open()
        try await sender.offer(edition(closed()))
        let isReady = Mutex(false)
        let isFull = Mutex(false)
        let next = watch.root.appending(path: "next.json").path
        var disk = Disk()
        disk.willWrite = {
            guard isReady.withLock({ $0 }), FileManager.default.fileExists(atPath: next) else { return }
            isFull.withLock { $0 = true }
            throw POSIXError(.ENOSPC)
        }
        let library = Library(store: watch.store(disk), quick: Nowhere(), slow: Nowhere())
        _ = try await library.open(isHiking: false)
        try library.keep(parcel: copy(of: #require(watch.onTheWay.first)))
        isReady.withLock { $0 = true }
        guard case .upToDate = await library.unpackParcels() else { return #expect(Bool(false)) }
        #expect(isFull.withLock { $0 })
        #expect(await library.edition?.number == 1)
        #expect(await library.word?.edition == 1)
        #expect(try await watch.open().number == 2)
    }

    /// The app is updated in the middle of a hike, and comes with another edition.
    @Test func anUpdateOfTheAppChangesNothingUnderAHike() async throws {
        try await watch.open()
        await watch.library.hikeBegan(in: [])
        // Without the coarse map, which the watch never had.
        #expect(watch.files("files").count == 5)
        let update = try closed(7)
        try FileManager.default.removeItem(at: watch.bundle)
        try update.write(to: watch.bundle)
        try FileManager.default.removeItem(at: watch.bundle.appending(path: update.name("overview")))
        let edition = try await watch.open(isHiking: true)
        #expect(edition.number == 1 && edition.hikes[0].access.status == .noClosureListed)
        #expect(try await edition.hike("a") != nil)
        #expect(await watch.library.hikeEnded()?.number == 7)
        #expect(try await watch.open().number == 7 && watch.files("files").isEmpty)
    }

    @Test func onlyTheNewestOfSeveralParcelsCounts() async throws {
        try await watch.open()
        try await sender.offer(edition(closed(2)))
        let old = try copy(of: #require(watch.onTheWay.first))
        try await sender.offer(edition(closed(3, ["b"])))
        // The older one was taken back.
        #expect(watch.onTheWay.count == 1 && watch.sent == 2)
        try watch.library.keep(parcel: old)
        try await watch.receive(from: sender)
        #expect(await watch.library.edition?.number == 3)
    }

    // MARK: What is wrong

    enum Damage: CaseIterable { case cutShort, contents, index, head, empty, unknownFile, missingFile, otherKey, older }

    @Test(arguments: Damage.allCases) func aWrongParcelChangesNothing(damage: Damage) async throws {
        try await watch.open()
        let word = watch.word
        // Nothing of it is on the watch but the attribution.
        var newer = try MadeUpEdition.make {
            $0.number = damage == .older ? 1 : 2
            $0.closed = ["a"]
            $0.hikes["west"] = ["c", "d"]
        }
        if damage == .otherKey {
            let object = try #require(try JSONSerialization.jsonObject(with: newer.index) as? [String: Any])
            let payload = try #require(Data(base64Encoded: object["payload"] as? String ?? ""))
            let phone = try Phone(newer)
            let other = Curve25519.Signing.PrivateKey()
            newer = try .make()
            try MadeUpEdition.signed(payload, with: other).write(to: phone.bundle.appending(path: AppIndex.name))
            let key = try #require(
                SigningKey(id: "made-up", base64: other.publicKey.rawRepresentation.base64EncodedString()))
            let store = LibraryStore(root: phone.root, bundle: phone.bundle, keys: [key])
            try await sender.offer(
                Library(store: store, quick: Nowhere(), slow: Nowhere()).open(isHiking: false))
        } else if damage == .older {
            let parcel = try temporaryFolder().appending(path: "parcel")
            try await EditionParcel.write(edition(newer), with: watch.word?.files ?? [], to: parcel)
            watch.onTheWay = [parcel]
        } else {
            try await sender.offer(edition(newer))
        }
        let parcel = try #require(watch.onTheWay.first)
        var data = try Data(contentsOf: parcel)
        let head = try #require(data.firstIndex(of: UInt8(ascii: "\n")))
        func changeHead(_ change: (inout [String]) -> Void) throws {
            var object = try #require(try JSONSerialization.jsonObject(with: data[..<head]) as? [String: Any])
            var files = try #require(object["files"] as? [String])
            #expect(files.count == 3)
            change(&files)
            object["files"] = files
            data = try JSONSerialization.data(withJSONObject: object) + data[head...]
        }
        switch damage {
        case .cutShort: data.removeLast(10)
        case .contents: data[data.count - 20] ^= 1
        case .index: data[head + 200] ^= 1
        case .head: data[2] ^= 1
        case .empty: data = Data()
        case .unknownFile: try changeHead { $0.insert("../../hike.json", at: 0) }
        case .missingFile: try changeHead { $0.removeLast() }
        case .otherKey, .older: break
        }
        try data.write(to: parcel)
        guard case .upToDate = try await watch.receive(from: sender) else { return #expect(Bool(false)) }
        #expect(await watch.library.edition?.number == 1 && watch.word?.edition == word?.edition)
        if [.cutShort, .contents, .missingFile].contains(damage) {
            // What came before the damage was whole.
            #expect(try #require(word).files.isStrictSubset(of: #require(watch.word).files))
        } else {
            #expect(watch.word == word)
        }
        #expect(watch.files("parcels").isEmpty && !watch.files("").contains("next.json"))
        // It works as before, nothing is left of it, and a good one still gets through.
        try await watch.open().check()
        #expect(watch.files("files").isEmpty && watch.files("parts").isEmpty)
        try await sender.offer(edition(closed(3)))
        try await watch.receive(from: sender)
        #expect(await watch.library.edition?.number == 3)
    }

    /// Such as by a worn disk, after the app was opened. Its size is the same.
    @Test func aDamagedFileIsNotTakenIntoTheNextEdition() async throws {
        try await watch.open()
        try await sender.offer(edition(closed()))
        try await watch.receive(from: sender)
        let second = try closed()
        let name = second.name("trails-east")
        let hash = try #require(second.files[name].map { SHA256.hash(data: $0).hex })
        // Only here: the app has come with other trails since.
        try FileManager.default.removeItem(at: watch.bundle)
        try MadeUpEdition.make { ($0.number, $0.hikes) = (1, ["east": ["a"], "west": ["c", "d"]]) }.write(
            to: watch.bundle)
        try await watch.open()
        #expect(watch.word?.files.contains(hash) == true)
        let place = watch.root.appending(path: "files/\(hash).gz")
        var data = try Data(contentsOf: place)
        data[data.count / 2] ^= 1
        try data.write(to: place)
        try await sender.offer(edition(closed(3, ["b"])))
        guard case .upToDate = try await watch.receive(from: sender) else { return #expect(Bool(false)) }
        #expect(await watch.library.edition?.number == 2 && watch.word?.files.contains(hash) == false)
        // It asks for that one again, and gets it right away.
        let parcel = try EditionParcel(#require(watch.onTheWay.first))
        #expect(parcel.files == [hash])
        guard case .new(let newer) = try await watch.receive(from: sender) else { return #expect(Bool(false)) }
        try newer.check()
        #expect(newer.number == 3 && newer.hikes[1].access.status == .closed)
    }

    /// A damaged file that can't be removed has the right size, so it would be taken for a good one.
    @Test func aDamagedFileThatStaysKeepsTheOldEdition() async throws {
        try await watch.open()
        try await sender.offer(edition(closed()))
        try await watch.receive(from: sender)
        let second = try closed()
        let hash = try #require(second.files[second.name("trails-east")].map { SHA256.hash(data: $0).hex })
        try FileManager.default.removeItem(at: watch.bundle)
        try MadeUpEdition.make { ($0.number, $0.hikes) = (1, ["east": ["a"], "west": ["c", "d"]]) }.write(
            to: watch.bundle)
        try await watch.open()
        let place = watch.root.appending(path: "files/\(hash).gz")
        var data = try Data(contentsOf: place)
        data[data.count / 2] ^= 1
        try data.write(to: place)
        try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: place.path)
        defer { try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: place.path) }
        try await sender.offer(edition(closed(3, ["b"])))
        guard case .upToDate = try await watch.receive(from: sender) else { return #expect(Bool(false)) }
        #expect(await watch.library.edition?.number == 2)
    }

    /// What was whole in it and checked is kept, and isn't sent again.
    @Test func aParcelThatWasCutShortLeavesWhatWasWhole() async throws {
        try await watch.open()
        try await sender.offer(
            edition(
                .make {
                    ($0.number, $0.closed) = (2, ["a"])
                    $0.hikes["west"] = ["c", "d"]
                }))
        let parcel = try #require(watch.onTheWay.first)
        let files = try EditionParcel(parcel).files
        #expect(files.count == 3)
        try Data(contentsOf: parcel).dropLast(10).write(to: parcel)
        try await watch.receive(from: sender)
        #expect(watch.word?.edition == 1)
        #expect(files.map { watch.word?.files.contains($0) } == [true, true, false])
    }

    /// Cut off at every single change to the disk in turn, the watch has the old edition or the new one, whole, and gets the
    /// new one in the end.
    @Test func aPowerCutWhileItIsTakenIn() async throws {
        let newer = try await edition(
            .make {
                ($0.number, $0.closed) = (2, ["a"])
                $0.hikes["west"] = ["c", "d"]
            })
        var seen: Set<Int> = []
        for changes in 0..<200 {
            let watch = try Watch(.make())
            let sender = EditionSender(link: watch)
            try await watch.open()
            await sender.offer(newer)
            let last = watch.onTheWay.popLast()
            let parcel = try #require(last)
            let cut = PowerCut(after: changes)
            if (try? await watch.open(disk: cut.disk)) != nil,
                (try? watch.library.keep(parcel: copy(of: parcel))) != nil
            {
                _ = await watch.library.unpackParcels()
            }
            let now = try await watch.open()
            try now.check()
            #expect(now.hikes.count == (now.number == 1 ? 3 : 4), "\(changes)")
            seen.insert(now.number)
            // Either the parcel is still there, or the phone sends it again.
            if case .new = await watch.library.unpackParcels() {
            } else if now.number == 1 {
                try watch.library.keep(parcel: copy(of: parcel))
                _ = await watch.library.unpackParcels()
            }
            let another = try await watch.open()
            #expect(another.number == 2 && another.hikes[0].access.status == .closed, "\(changes)")
            #expect(watch.files("files").count == 5 && watch.files("parts").isEmpty, "\(changes)")
            #expect(watch.files("parcels").isEmpty && !watch.files("").contains { $0.hasSuffix(".new") }, "\(changes)")
            if !cut.hasCome {
                #expect(seen == [1, 2] && changes > 5)
                return
            }
        }
        Issue.record("It never ended")
    }

    @Test func aFullWatchKeepsWhatItHas() async throws {
        try await watch.open()
        try await sender.offer(edition(closed()))
        let library = Library(
            store: watch.store(), quick: Nowhere(), slow: Nowhere(), space: FreeSpace { _ in FreeSpace.keptForTrails })
        _ = try await library.open(isHiking: false)
        try library.keep(parcel: copy(of: #require(watch.onTheWay.first)))
        guard case .upToDate = await library.unpackParcels() else { return #expect(Bool(false)) }
        #expect(await library.edition?.number == 1 && watch.files("parcels").isEmpty)
    }

    /// On the watch only one hike of a region is read, as there is little memory.
    @Test func aHikeIsTheSameOnBoth() async throws {
        let made = try MadeUpEdition.make { $0.closed = ["b"] }
        let (phone, watch) = (try await edition(made), try await Watch(made).open())
        for id in ["a", "b", "c"] { #expect(try await phone.hike(id) == watch.hike(id)) }
        #expect(try await watch.hike("z") == nil)
    }

    /// Only what a route needs is read there: the trails around it, with their closures and heights.
    @Test func aRouteIsTheSameOnBoth() async throws {
        let text = heightText([[200, 230, 210]])
        let made = try MadeUpEdition.make {
            ($0.length, $0.heights, $0.closed) = (2000, ["a": text, "b": text], ["c"])
        }
        let (phone, watch) = (try await edition(made), try await Watch(made).open())
        // "a", "b" and "c" lie one behind the other, and "c" is in another region.
        func line(_ id: Character) -> [Coordinate] {
            let east = Double(id.asciiValue!) * 2000 - 200_000
            return [at(east, 0), at(east + 1000, 300), at(east + 2000, 0)]
        }
        // The first ends before the closed one begins.
        let (open, shut) = (route(line("a") + [line("b")[1]]), route(line("b") + line("c").dropFirst()))
        for route in [open, shut] {
            let (here, there) = (await phone.plan(route), await watch.plan(route))
            #expect(here.route == there.route && here.hike == there.hike && here.along == there.along)
            #expect(here.closed == there.closed && here.isReady == there.isReady && here.climb == there.climb)
        }
        let plan = await watch.plan(open)
        #expect(plan.isReady && (plan.climb?.up ?? 0) > 40)
        // Nobody is led into what is closed.
        let blocked = await watch.plan(shut)
        #expect(!blocked.isReady && blocked.closedLength > 1900 && blocked.hike.route == nil)
    }

    /// A list of routes on a watch. What each says is the same as when it is opened alone.
    @Test func theWatchReadsARegionOnceForAllRoutes() async throws {
        let made = try MadeUpEdition.make {
            $0.lines = [
                "a": [at(0, 0), at(900, 0)], "b": [at(0, 5000), at(900, 5000)], "c": [at(0, 9000), at(900, 9000)],
            ]
        }
        let names = Mutex<[String]>([])
        let open = try await Watch(made).open(disk: Disk(willRead: { name in names.withLock { $0.append(name) } }))
        let routes = [0.0, 5000, 9000, 50_000].map { route([at(100, $0), at(800, $0)]) }
        names.withLock { $0 = [] }
        let together = await open.plan(routes) { [$1.isReady, $1.isUnread] }
        let read = names.withLock { $0 }
        #expect(!read.isEmpty && Set(read).count == read.count, "\(read)")
        for (route, part) in zip(routes, together) {
            let alone = await open.plan(route)
            #expect(part == [alone.isReady, alone.isUnread])
        }
        #expect(await open.plan([]) { $1.isReady }.isEmpty)
        // "c" is in another region. When that can't be read the others can still be walked.
        let region = try #require(open.outline("c")?.region.flatMap(open.region))
        try Data("x".utf8).write(to: #require(open.store.url(of: region.trails)))
        #expect(await open.plan(routes) { $1.isUnread } == [false, false, true, false])
    }

    @Test func aTrailIsFoundWhateverIsInItsWords() throws {
        func feature(_ id: String, _ about: String) -> [String: Any] {
            [
                "type": "Feature",
                "properties": [
                    "id": id, "name": about, "place": "", "shape": "loop", "trail_miles": 1, "confidence": "unverified",
                    "parking": [["lon": -84, "lat": 45]], "sources": ["DNR"], "issues": [],
                ],
                "geometry": ["type": "LineString", "coordinates": [[-83, 45], [-84, 45]]],
            ]
        }
        // Brackets, quotes and another trail's name in a text, and things before and after the list.
        let file: [String: Any] = [
            "a": [["id": "two"], [1, 2]], "z": ["two": "2"], "heights": ["one": "two", "two": #"cX "A\"#, "x": "one"],
            "features": [
                feature("one", #"}]} "two" \"#), feature("three/\u{e9}", #"{"id":"two"}"#), feature("two", "]]"),
            ],
        ]
        for options in [JSONSerialization.WritingOptions.sortedKeys, .prettyPrinted] {
            let data = try JSONSerialization.data(withJSONObject: file, options: options)
            func names(_ ids: Set<String>) -> [String] { RegionTrails.hikes(ids, in: data).map(\.name) }
            #expect(names(["one"]) == [#"}]} "two" \"#])
            #expect(names(["two"]) == ["]]"])
            #expect(names(["four"]).isEmpty)
            #expect(RegionTrails.hikes(["one", "two", "three/\u{e9}", "four"], in: data).count == 3)
            for ids: Set in [["one", "two"], ["two"], ["four"]] {
                let hikes = RegionTrails.hikes(ids, in: data, withHeights: true)
                #expect(hikes.map(\.name) == names(ids))
                for hike in hikes {
                    let text = hike.heights?.pieces(on: hike).first?.text
                    #expect(text == (hike.id == "one" ? "two" : #"cX "A\"#))
                }
            }
            #expect(RegionTrails.hikes(["one"], in: data).allSatisfy { $0.heights == nil })
        }
    }

    /// Of two with the same name it is always the first, however many are asked for. And a name can be written with escapes.
    @Test func aTrailIsTheSameOneAloneAndWithOthers() throws {
        func feature(_ id: String, _ name: String) -> String {
            #"{"type":"Feature","properties":{"id":"\#(id)","name":"\#(name)","place":"","shape":"loop","trail_miles":1,"confidence":"unverified","parking":[],"sources":[],"issues":[]},"geometry":{"type":"LineString","coordinates":[[-83,45],[-84,45]]}}"#
        }
        let features = [
            feature("a", "first"), feature("a", "second"), feature(#"\u0062"#, "b"), feature("c/d", "c"),
            feature(#"e\/f"#, "e"),
            // Named like another one, and the same letter written in two ways.
            feature("e\u{301}", "a"), feature("\u{e9}", "second"),
        ]
        let data = Data(#"{"features":[\#(features.joined(separator: ","))]}"#.utf8)
        let ids: Set = ["a", "b", "c/d", "e/f", "\u{e9}"]
        let all = RegionTrails.hikes(ids, in: data)
        // In the order of the file, as on the phone.
        #expect(all.map(\.id) == ["a", "b", "c/d", "e/f", "\u{e9}"])
        #expect(all.map(\.name) == ["first", "b", "c", "e", "a"])
        for hike in all { #expect(RegionTrails.hikes([hike.id], in: data) == [hike]) }
    }

    /// Unpacked, the trails of a region have up to 11 MB. Once for each trail nearby took more memory than a watch has.
    @Test func theWatchReadsARegionOnceForAllTrailsAroundAPlace() async throws {
        let edition = try MadeUpEdition.make {
            $0.lines = [
                "a": [at(100, 0), at(200, 0)], "b": [at(300, 0), at(400, 0)], "c": [at(500, 0), at(600, 0)],
            ]
        }
        let watch = try Watch(edition)
        let names = Mutex<[String]>([])
        let disk = Disk(willRead: { name in names.withLock { $0.append(name) } })
        let open = try await watch.open(disk: disk)
        names.withLock { $0 = [] }
        let around = try await open.surroundings(of: at(0, 0))
        #expect(around.hike(named: "", withTrails: true).lines.count == 3)
        let read = names.withLock { $0 }
        #expect(!read.isEmpty && Set(read).count == read.count, "\(read)")
    }
}

/// When the phone sends, and when it doesn't.
@MainActor
struct EditionSenderTests {
    private final class Clock { var now = Date(timeIntervalSince1970: 1_800_000_000) }
    private let watch: Watch
    private let sender: EditionSender
    private let clock = Clock()

    init() throws {
        watch = try Watch(.make())
        let clock = clock
        sender = EditionSender(link: watch) { clock.now }
    }

    @Test func nothingHappensWithoutAWatchThatHasTheApp() async throws {
        try await sender.offer(edition(closed()))
        // Its app was never opened.
        #expect(watch.sent == 0 && watch.filesForThePhone.isEmpty)
        try await watch.open()
        let folder = watch.folder
        watch.folder = nil
        await sender.look()
        #expect(watch.sent == 0)
        watch.folder = folder
        await sender.look()
        #expect(watch.sent == 1)
    }

    @Test func aWatchThatIsAheadGetsNothing() async throws {
        let ahead = try Watch(closed(3))
        try await ahead.open()
        let sender = EditionSender(link: ahead)
        for number in [2, 3] { try await sender.offer(edition(closed(number))) }
        #expect(ahead.sent == 0 && ahead.filesForThePhone.isEmpty)
    }

    @Test func aParcelThatFailsIsSentAgainMoreAndMoreRarely() async throws {
        try await watch.open()
        try await sender.offer(edition(closed()))
        func fail() async throws {
            let last = watch.onTheWay.popLast()
            await sender.isDone(with: try #require(last), hasFailed: true)
        }
        // Once right away, as the system then waits for the watch by itself.
        try await fail()
        #expect(watch.sent == 2)
        for (sent, wait) in [(2, 60.0), (3, 300), (4, 3600), (5, 3600)] {
            try await fail()
            await sender.look()
            clock.now += wait - 1
            await sender.look()
            #expect(watch.sent == sent && watch.filesForThePhone == ["sent.json"])
            clock.now += 1
            await sender.look()
            #expect(watch.sent == sent + 1)
        }
        try await watch.receive(from: sender)
        #expect(watch.word?.edition == 2)
    }

    /// Such as on a full watch.
    @Test func aParcelWithoutAnAnswerIsSentAgainAfterADay() async throws {
        try await watch.open()
        try await sender.offer(edition(closed()))
        let last = watch.onTheWay.popLast()
        await sender.isDone(with: try #require(last), hasFailed: false)
        clock.now += 86_399
        await sender.look()
        #expect(watch.sent == 1)
        clock.now += 1
        await sender.look()
        #expect(watch.sent == 2)
        // A clock that was set back doesn't stop it.
        clock.now -= 10 * 86_400
        await sender.look()
        #expect(watch.sent == 3)
    }

    @Test func aWatchThatLacksMoreThanItSaidGetsThatToo() async throws {
        try await watch.open()
        let newer = try closed()
        try await sender.offer(edition(newer))
        // One that both editions have.
        let lost = watch.word?.files.first { newer.name("attribution").contains($0.prefix(16)) }
        try watch.word?.files.remove(#require(lost))
        await sender.look()
        #expect(watch.sent == 2 && watch.onTheWay.count == 1)
        // What it needs is in that one, also once it says that it needs less.
        await watch.say()
        await sender.look()
        #expect(watch.sent == 2)
    }

    @Test func anotherWatchGetsItToo() async throws {
        try await watch.open()
        try await sender.offer(edition(closed()))
        watch.folder = try temporaryFolder()
        await sender.look()
        #expect(watch.sent == 2)
    }

    @Test func aParcelThatWasBeingWrittenWhenTheAppWasClosedIsWrittenAgain() async throws {
        try await watch.open()
        let folder = try #require(watch.folder)
        let cut = EditionSender.Sent(
            edition: 2, files: Set((0..<9).map(String.init)),
            file: HikeOutbox.Sent("cut.parcel", at: clock.now.timeIntervalSince1970, after: nil))
        try JSONEncoder().encode(cut).write(to: folder.appending(path: "sent.json"))
        try Data("half".utf8).write(to: folder.appending(path: "cut.parcel"))
        let made = try closed()
        var phone = try Phone(made)
        phone.free = 1
        try await sender.offer(phone.library().open(isHiking: false))
        #expect(watch.sent == 1 && watch.filesForThePhone.count == 2 && !watch.filesForThePhone.contains("cut.parcel"))
    }

    @Test func aPhoneThatCanNotNoteWhatItSendsSendsNothing() async throws {
        try await watch.open()
        watch.folder = URL(filePath: "/dev/null/none")
        try await sender.offer(edition(closed()))
        #expect(watch.sent == 0)
    }

    /// Two at the same time, such as when the app opens and the watch says something.
    @Test func nothingIsSentTwice() async throws {
        try await watch.open()
        let (second, third) = (try await edition(closed(2)), try await edition(closed(3, ["b"])))
        async let a: Void = sender.offer(second)
        async let b: Void = sender.look()
        async let c: Void = sender.offer(third)
        async let d: Void = sender.look()
        _ = await (a, b, c, d)
        #expect(watch.onTheWay.count == 1)
        try await watch.receive(from: sender)
        #expect(await watch.library.edition?.number == 3)
        #expect(watch.filesForThePhone == ["sent.json"])
    }

    @Test func anOlderEditionThatComesLateIsNotSent() async throws {
        try await watch.open()
        try await sender.offer(edition(closed(3)))
        try await sender.offer(edition(closed(2)))
        #expect(watch.sent == 1)
        try await watch.receive(from: sender)
        #expect(await watch.library.edition?.number == 3 && watch.sent == 1)
    }

    @Test func theWordOfTheWatchCanBeSent() throws {
        let word = EditionWord(edition: 7, files: ["b", "a"])
        #expect(EditionWord(word.message) == word)
        #expect(PropertyListSerialization.propertyList(word.message, isValidFor: .binary))
        #expect(EditionWord([:]) == nil && EditionWord(["edition": "7", "files": [1]]) == nil)
    }
}
