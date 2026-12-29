import Foundation
import Synchronization
import Testing

@testable import TrailKit

/// A watch whose app stops in the middle of something, and is opened again.
private final class Watch: Sendable {
    let folder: URL
    /// Which app is on it, and whether it opens in front.
    let (build, isInFront): (String, Bool)
    let disk: Disk

    init(_ edition: MadeUpEdition) throws {
        folder = try temporaryFolder()
        (build, isInFront, disk) = ("1", true, Disk())
        try edition.write(to: folder.appending(path: "App"))
    }

    /// The disk as it is now, with the app gone.
    init(after watch: Watch, build: String? = nil, isInFront: Bool = true, disk: Disk = Disk()) throws {
        folder = try temporaryFolder().appending(path: "Watch")
        (self.build, self.isInFront, self.disk) = (build ?? watch.build, isInFront, disk)
        try FileManager.default.copyItem(at: watch.folder, to: folder)
    }

    func notes() -> StepNotes {
        let notes = StepNotes(folder: folder.appending(path: "Notes"), build: build)
        notes.app(isInFront: isInFront)
        return notes
    }

    /// The app opens.
    func library() -> (library: Library, notes: StepNotes) {
        let notes = notes()
        var store = LibraryStore(
            root: folder.appending(path: "Trails"), bundle: folder.appending(path: "App"), keys: [MadeUpEdition.key],
            isOnWatch: true)
        (store.notes, store.disk) = (notes, disk)
        return (Library(store: store, quick: Nowhere(), slow: Nowhere()), notes)
    }

    func files(_ name: String) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.appending(path: name).path)) ?? []).sorted()
    }
}

/// Opens the app and has it use `parcel`, as far as it gets.
@discardableResult
private func use(_ parcel: URL?, on watch: Watch, isHiking: Bool = false) async throws -> (Edition, StepNotes) {
    let (library, notes) = watch.library()
    _ = try await library.open(isHiking: isHiking)
    if let parcel { try? library.keep(parcel: copy(of: parcel), of: nil) }
    _ = await library.unpackParcels()
    let edition = try #require(await library.edition)
    await library.wasShown(edition.number, isSure: true)
    return (edition, notes)
}

/// The system gives it another name each time.
private func copy(of file: URL) throws -> URL {
    let copy = try temporaryFolder().appending(path: UUID().uuidString)
    try FileManager.default.copyItem(at: file, to: copy)
    return copy
}

private func made(_ number: Int, closed: Set<String>) throws -> MadeUpEdition {
    try .make { ($0.number, $0.closed) = (number, closed) }
}

private func parcel(_ edition: MadeUpEdition) async throws -> URL {
    let phone = try await Phone(edition).library().open(isHiking: false)
    let file = try temporaryFolder().appending(path: "\(edition.number).parcel")
    try EditionParcel.write(phone, with: Set(phone.index.trailFiles.map(\.sha256)), to: file)
    return file
}

struct OpensAnywayTests {
    /// At every single change of the disk and every reading of a file the app is stopped, and once more at the same place. The
    /// third time it is there with trails, whatever it was.
    @Test(arguments: [false, true])
    func whereverItStopsItOpensAgain(isInFront: Bool) async throws {
        let (second, third) = (
            try await parcel(made(2, closed: ["a"])), try await parcel(made(3, closed: ["b"]))
        )
        let start = try Watch(.make())
        // It has used the second one for a while.
        #expect(try await use(second, on: start).0.number == 2)

        struct Stopped {
            let watch: Watch
            /// What is most likely to stop it, and takes the most memory.
            let isReading: Bool
        }
        /// Stops at the nth place, and gives the disk as it is then. Nil when there are fewer.
        func stop(_ watch: Watch, at place: Int, _ parcel: URL?) async throws -> Stopped? {
            let count = Mutex(0)
            let from = Mutex<Watch?>(nil)
            let after = Mutex<Stopped?>(nil)
            var disk = Disk()
            let look: @Sendable (Bool) -> Void = { isReading in
                let isIt = count.withLock {
                    $0 += 1
                    return $0 == place
                }
                guard isIt, let watch = from.withLock({ $0 }), let now = try? Watch(after: watch) else { return }
                after.withLock { $0 = Stopped(watch: now, isReading: isReading) }
            }
            disk.willChange = { look(false) }
            disk.willRead = { _ in look(true) }
            let stopped = try Watch(after: watch, isInFront: isInFront, disk: disk)
            from.withLock { $0 = stopped }
            try await use(parcel, on: stopped)
            return after.withLock { $0 }
        }

        var (place, reads) = (1, 0)
        while let once = try await stop(start, at: place, third) {
            // What is on the watch can be used, and it isn't what came with the app.
            let (after, notes) = try await use(nil, on: Watch(after: once.watch))
            // Only when the second one itself couldn't be opened is it the one in the app. While a newer one comes, that one is
            // blamed, although the second is still in use.
            let isOpen = !once.watch.files("Trails/parcels").isEmpty
            #expect([2, 3].contains(after.number) || !isOpen && notes.isAside(.edition(2)), "place \(place)")
            if isInFront, once.isReading {
                reads += 1
                let left = try Watch(after: once.watch).notes().aside
                #expect(!left.isEmpty && !(isOpen && left.contains(.edition(2))), "place \(place)")
            }
            // The file comes again, and it stops wherever it is by then.
            for again in [1, 4, 7, 11] {
                guard let twice = try await stop(once.watch, at: again, third) else { continue }
                let (edition, notes) = try await use(third, on: Watch(after: twice.watch))
                // It says so when it isn't the newest.
                #expect(edition.number == 3 || notes.hasAsideNewer(than: edition.number), "\(place), \(again)")
            }
            place += 1
        }
        #expect(place > 15 && (reads > 5 || !isInFront))
    }

    /// The app is stopped in this step.
    private func stopped(_ watch: Watch, _ place: StepNotes.Place, _ thing: StepNotes.Thing) throws -> Watch {
        _ = watch.notes().begin(place, [thing])
        return try Watch(after: watch, isInFront: watch.isInFront)
    }

    @Test func aFileThatStopsTheAppIsNotTakenAgain() async throws {
        let file = try await parcel(made(2, closed: ["a"]))
        // From an older iPhone app, which doesn't say what is in it, and from one that does.
        for number in [nil, 2] {
            let thing = number.map(StepNotes.Thing.edition) ?? .file(.parcel, file)
            let watch = try stopped(Watch(.make()), .keepTrails, thing)
            let (library, notes) = watch.library()
            #expect(try await library.open(isHiking: false).number == 1 && notes.hasAsideNewer(than: 1))
            let come = try copy(of: file)
            #expect(throws: LibraryProblem.self) { try library.keep(parcel: come, of: number) }
            #expect(watch.files("Trails/parcels").isEmpty)
            #expect(AsideWord(notes.aside).editions == (number.map { [$0] } ?? []))
            // A newer one is tried, and then nothing is said of the older any more.
            try library.keep(parcel: await parcel(made(3, closed: ["b"])), of: 3)
            _ = await library.unpackParcels()
            #expect(await library.edition?.number == 3)
            await library.wasShown(3, isSure: true)
            #expect(notes.aside.isEmpty && watch.files("Notes") == ["aside"])
        }
    }

    /// An older iPhone app doesn't say what is in it. Wherever it has stopped the app, the same file is known when it comes again.
    @Test(arguments: [StepNotes.Place.keepTrails, .unpack])
    func aFileNobodyHasNamedIsKnownWhenItComesAgain(_ place: StepNotes.Place) async throws {
        let file = try await parcel(made(2, closed: ["a"]))
        let start = try Watch(.make())
        let (library, _) = start.library()
        _ = try await library.open(isHiking: false)
        if place == .keepTrails {
            _ = start.notes().begin(place, [.file(.parcel, try copy(of: file))])
        } else {
            try library.keep(parcel: copy(of: file))
            let store = LibraryStore(
                root: start.folder.appending(path: "Trails"), bundle: nil, keys: [], isOnWatch: true)
            _ = start.notes().begin(place, store.things(of: try #require(store.parcels().first)))
        }
        let watch = try Watch(after: start)
        let (again, notes) = watch.library()
        #expect(try await again.open(isHiking: false).number == 1)
        _ = await again.unpackParcels()
        #expect(await again.edition?.number == 1 && notes.hasAsideNewer(than: 1))
        for _ in 0..<2 {
            let come = try copy(of: file)
            #expect(throws: LibraryProblem.self) { try again.keep(parcel: come) }
        }
        #expect(watch.files("Trails/parcels").isEmpty)
        // Another one is another.
        let newer = try await parcel(made(3, closed: ["b"]))
        try again.keep(parcel: copy(of: newer))
        _ = await again.unpackParcels()
        #expect(await again.edition?.number == 3)
    }

    /// The moment for which the old one was on the screen is over right after a newer one has taken its place on the disk.
    @Test func whatWasOnTheScreenSaysNothingAboutANewerOne() async throws {
        let start = try Watch(.make())
        try await use(parcel(made(2, closed: ["a"])), on: start)
        let (library, _) = start.library()
        #expect(try await library.open(isHiking: false).number == 2)
        try library.keep(parcel: await parcel(made(3, closed: ["b"])), of: 3)
        _ = await library.unpackParcels()
        let notes = start.files("Notes")
        await library.wasShown(2, isSure: true)
        await library.willBeShown(2)
        await library.wasShown(2, isSure: false)
        #expect(start.files("Trails").contains("before.json") && start.files("Notes") == notes && notes.count == 1)
        // So when the newer one stops the app, there is the one from before.
        let (edition, all) = try await use(nil, on: Watch(after: start))
        #expect(edition.number == 2 && all.isAside(.edition(3)))
    }

    /// The iPhone has said what is in it, so the watch can say what it couldn't open, however early it was stopped.
    @Test func whatIsInAFileIsKnownFromTheStart() async throws {
        let start = try Watch(.make())
        let (library, _) = start.library()
        _ = try await library.open(isHiking: false)
        try library.keep(parcel: await parcel(made(2, closed: ["a"])), of: 2)
        let name = try #require(start.files("Trails/parcels").first)
        let store = LibraryStore(root: start.folder.appending(path: "Trails"), bundle: nil, keys: [], isOnWatch: true)
        let things = store.things(of: try #require(store.parcels().first))
        #expect(name.hasSuffix(".2") && things.count == 2 && things[1] == .edition(2))
        _ = start.notes().begin(.unpack, things)
        #expect(try await use(nil, on: start).0.number == 1 && AsideWord(start.notes().aside).editions == [2])
    }

    @Test func whatStopsTheAppWhileItIsUnpackedGoes() async throws {
        let start = try Watch(.make())
        let (library, _) = start.library()
        _ = try await library.open(isHiking: false)
        try library.keep(parcel: await parcel(made(2, closed: ["a"])), of: 2)
        let watch = try stopped(start, .unpack, .edition(2))
        let (edition, notes) = try await use(nil, on: watch)
        #expect(edition.number == 1 && notes.hasAsideNewer(than: 1) && watch.files("Trails/parcels").isEmpty)
        // Another build tries it again.
        let updated = try Watch(after: watch, build: "2")
        #expect(try await use(parcel(made(2, closed: ["a"])), on: updated).0.number == 2)
    }

    /// Not back to what came with the app, if there was something newer.
    @Test func anEditionThatStopsTheAppGivesWayToTheOneBefore() async throws {
        let start = try Watch(.make())
        try await use(parcel(made(2, closed: ["a"])), on: start)
        let (library, _) = start.library()
        _ = try await library.open(isHiking: false)
        try library.keep(parcel: await parcel(made(3, closed: ["b"])))
        // It was never on the screen.
        guard case .new = await library.unpackParcels() else { return #expect(Bool(false)) }
        let watch = try Watch(after: start)
        let (edition, notes) = try await use(nil, on: watch)
        #expect(edition.number == 2 && edition.hikes[0].access.status == .closed && notes.hasAsideNewer(than: 2))
        // And so the next time, with all its files.
        let (again, _) = try await use(nil, on: Watch(after: watch))
        #expect(again.number == 2)
        try again.check()
        // When that stops the app too, there is still the one that came with it.
        let last = try Watch(after: stopped(watch, .open, .edition(2)))
        let (bundled, all) = try await use(nil, on: last)
        #expect(bundled.number == 1 && all.hasAsideNewer(than: 1) && AsideWord(all.aside).editions == [2, 3])
        #expect(last.files("Trails/files").isEmpty)
    }

    /// Whatever the notes say of it.
    @Test func whatCameWithTheAppIsNeverLeftAside() async throws {
        let watch = try stopped(Watch(.make()), .open, .edition(1))
        let (edition, _) = try await use(nil, on: watch)
        #expect(edition.number == 1)
    }

    @Test func inTheBackgroundOneTimeIsNotEnough() async throws {
        let start = try Watch(.make())
        try await use(parcel(made(2, closed: ["a"])), on: start)
        let back = try Watch(after: start, isInFront: false)
        let once = try stopped(back, .open, .edition(2))
        #expect(try await use(nil, on: Watch(after: once, isInFront: false)).0.number == 2)
        #expect(try await use(nil, on: stopped(once, .open, .edition(2))).0.number == 1)
    }

    /// A hike under way goes on on the edition it began with, so that needs two in front too.
    @Test func duringAHikeOneTimeIsNotEnough() async throws {
        let start = try Watch(.make())
        try await use(parcel(made(2, closed: ["a"])), on: start)
        let (library, _) = start.library()
        _ = try await library.open(isHiking: true)
        let once = try Watch(after: start)
        let (second, _) = once.library()
        #expect(try await second.open(isHiking: true).number == 2)
        let twice = try Watch(after: once)
        #expect(try await twice.library().library.open(isHiking: true).number == 1)
    }

    /// Closures that were on the watch are taken in right before a hike begins, which then goes on on them.
    @Test func whatCameRightBeforeAHikeIsNotBlamedForIt() async throws {
        let watch = try Watch(.make())
        let (library, _) = watch.library()
        _ = try await library.open(isHiking: false)
        try library.keep(parcel: await parcel(made(2, closed: ["a"])), of: 2)
        _ = await library.unpackParcels()
        #expect(watch.files("Notes").count == 1)
        await library.hikeBegan(in: [])
        #expect(watch.files("Notes").isEmpty)
        // The app is stopped during the hike.
        let (after, notes) = try Watch(after: watch).library()
        #expect(try await after.open(isHiking: true).number == 2 && notes.aside.isEmpty)
    }

    /// Only once it has been on the screen.
    @Test func theOneBeforeGoesWhenItIsNotNeededAnyMore() async throws {
        let watch = try Watch(.make())
        try await use(parcel(made(2, closed: ["a"])), on: watch)
        let (library, _) = watch.library()
        _ = try await library.open(isHiking: false)
        try library.keep(parcel: await parcel(made(3, closed: ["b"])))
        _ = await library.unpackParcels()
        #expect(watch.files("Trails").contains("before.json"))
        // The app went to the background too soon.
        await library.wasShown(3, isSure: false)
        #expect(watch.files("Trails").contains("before.json") && watch.files("Notes").isEmpty)
        await library.willBeShown(3)
        #expect(watch.files("Notes").count == 1)
        await library.wasShown(3, isSure: true)
        #expect(!watch.files("Trails").contains("before.json") && watch.files("Notes").isEmpty)
        try await use(nil, on: watch)
        #expect(watch.files("Trails/files").count == 5)
    }

    /// The notes are of no use then, and nothing else changes.
    @Test func onAFullDiskItOpens() async throws {
        let start = try Watch(.make())
        try await use(parcel(made(2, closed: ["a"])), on: start)
        var disk = Disk()
        disk.willWrite = { throw POSIXError(.ENOSPC) }
        let full = try Watch(after: start, disk: disk)
        #expect(try await use(nil, on: full).0.number == 2)
        try FileManager.default.removeItem(at: full.folder.appending(path: "Notes"))
        try Data().write(to: full.folder.appending(path: "Notes"))
        #expect(try await use(nil, on: full).0.number == 2)
    }

    // MARK: To the iPhone

    @Test func theIPhoneDoesNotSendItForEver() async throws {
        @MainActor final class End: WatchEnd {
            let folder: URL?
            var word: EditionWord? = EditionWord(edition: 1, files: [])
            var aside = AsideWord()
            var sent: [Int] = []
            init(_ folder: URL) { self.folder = folder }
            func send(_ parcel: URL, of edition: Int) { sent.append(edition) }
            func takeBack() {}
        }
        let end = await End(try temporaryFolder())
        let time = Mutex(1_000_000.0)
        let sender = await EditionSender(link: end) { Date(timeIntervalSince1970: time.withLock { $0 }) }
        let second = try await Phone(made(2, closed: ["a"])).library().open(isHiking: false)
        await sender.offer(second)
        await MainActor.run { end.aside = AsideWord(message: AsideWord([.edition(2)]).message) }
        for _ in 0..<5 {
            time.withLock { $0 += 100_000 }
            await sender.look()
        }
        #expect(await end.sent == [2])
        // A newer one is something else.
        let third = try await Phone(made(3, closed: ["b"])).library().open(isHiking: false)
        await sender.offer(third)
        #expect(await end.sent == [2, 3])
        await MainActor.run { end.aside = AsideWord([.edition(2), .edition(3)]) }
        await sender.look()
        // Another build of the watch app says it no more, and gets it right away.
        await MainActor.run { end.aside = AsideWord(message: nil) }
        await sender.look()
        await sender.look()
        #expect(await end.sent == [2, 3, 3])
    }

    @Test func whatIsSaidCanBeReadAndIsAllowed() {
        let word = AsideWord([.edition(7), .init(.own, "ab"), .init(.route, "r"), .init(.parcel, "p")])
        #expect(word.editions == [7] && word.own == ["ab"] && !word.isEmpty)
        #expect(AsideWord(message: word.message) == word)
        #expect(PropertyListSerialization.propertyList(word.message, isValidFor: .binary))
        #expect(AsideWord(message: ["editions": "x", "own": 5]).isEmpty && AsideWord(message: nil).isEmpty)
    }
}

/// The hiker's routes and favorites.
struct OwnListOpensAnywayTests {
    private let folder: URL
    private let route = Route(name: "Mine", savedAt: 1, line: [at(0, 0), at(500, 0)])

    init() throws { folder = try temporaryFolder() }

    private func open(build: String = "1") -> (store: OwnListStore, notes: StepNotes) {
        let notes = StepNotes(folder: folder.appending(path: "Notes"), build: build)
        return (OwnListStore(root: folder.appending(path: "Own"), notes: notes), notes)
    }

    private func named(_ name: String) -> OwnList {
        var route = route
        route.name = name
        return OwnList(routes: [route])
    }

    private func names(_ store: OwnListStore) throws -> [String] { try store.held().list.routes.map(\.name) }

    @Test func aListThatStopsTheAppGivesWayToTheOneBefore() throws {
        var (store, notes) = open()
        try store.keep(named("One"), number: 1)
        store.takeNew()
        store.wasShown(try store.held().word)
        try store.keep(named("Two"), number: 2)
        store.takeNew()
        let word = try store.held().word
        #expect(try names(store) == ["Two"])
        // While it is on the screen for the first time.
        _ = store.willBeShown(word)
        (store, notes) = open()
        #expect(try names(store) == ["One"] && store.held().word.number == 1)
        #expect(AsideWord(notes.aside).own == [word.state])
        // The very same comes again in another file, and then a newer one.
        #expect(throws: OwnParcel.Problem.self) { try store.keep(named("Two"), number: 3) }
        let file = try temporaryFolder().appending(path: "two.own")
        try OwnParcel(number: 3, named("Two")).write(to: file)
        // Also when an older iPhone app doesn't say which it is.
        try store.keep(parcel: file)
        store.takeNew()
        #expect(try names(store) == ["One"])
        try store.keep(named("Three"), number: 4)
        store.takeNew()
        #expect(try names(store) == ["Three"])
        // After an update of the app it can come again.
        (store, notes) = open(build: "2")
        try store.keep(named("Two"), number: 5)
        store.takeNew()
        #expect(try names(store) == ["Two"] && notes.aside.isEmpty)
    }

    @Test func aFileThatStopsTheAppIsNotTakenAgain() throws {
        let file = try temporaryFolder().appending(path: "one.own")
        let parcel = try OwnParcel(number: 5, named("One"))
        for state in [nil, parcel.word.state] {
            try parcel.write(to: file)
            _ = open().notes.begin(.keepOwn, [state.map { .init(.own, $0) } ?? .file(.list, file)])
            let (store, _) = open()
            #expect(throws: OwnParcel.Problem.self) { try store.keep(parcel: file, state: state) }
            store.takeNew()
            #expect(try store.held().list.isEmpty)
        }
    }

    /// An older iPhone app doesn't say which list it is.
    @Test(arguments: [StepNotes.Place.keepOwn, .readOwn])
    func aFileNobodyHasNamedIsKnownWhenItComesAgain(_ place: StepNotes.Place) throws {
        let parcel = try OwnParcel(number: 5, named("One"))
        func come() throws -> URL {
            let file = try temporaryFolder().appending(path: UUID().uuidString)
            try parcel.write(to: file)
            return file
        }
        if place == .keepOwn {
            _ = open().notes.begin(place, [.file(.list, try come())])
        } else {
            try open().store.keep(parcel: come())
            let inbox = folder.appending(path: "Own/new")
            let files = try FileManager.default.contentsOfDirectory(at: inbox, includingPropertiesForKeys: nil)
            // Stopped before anything in it was read.
            _ = open().notes.begin(place, files.map { .file(.list, $0) })
        }
        let (store, _) = open()
        store.takeNew()
        #expect(try store.held().list.isEmpty)
        let file = try come()
        #expect(throws: OwnParcel.Problem.self) { try store.keep(parcel: file) }
        try OwnParcel(number: 6, named("Two")).write(to: file)
        try store.keep(parcel: file)
        store.takeNew()
        #expect(try names(store) == ["Two"])
    }

    /// The old list was on the screen for its moment while a newer one took its place on the disk.
    @Test func whatWasOnTheScreenSaysNothingAboutANewerOne() throws {
        let (store, _) = open()
        try store.keep(named("One"), number: 1)
        store.takeNew()
        let old = try store.held().word
        store.wasShown(old)
        try store.keep(named("Two"), number: 2)
        store.takeNew()
        store.wasShown(old)
        let new = try store.held().word
        store.wasShown(old)
        _ = store.willBeShown(new)
        // That stops the app. The one before it is on the screen then, for as long as it likes, and stays.
        for _ in 0..<3 {
            let (store, notes) = open()
            #expect(try names(store) == ["One"] && notes.isAside(.init(.own, new.state)))
            store.wasShown(try store.held().word)
        }
    }

    /// Without a list there is nothing to be stopped by.
    @Test func whereThereIsNoListNothingIsNoted() throws {
        let (store, notes) = open()
        #expect(try store.held().list.isEmpty)
        // The next note is the first.
        _ = notes.begin(.readOwn, [.init(.own, "x")])
        let folder = folder.appending(path: "Notes")
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["1-1"])
    }

    /// Reading it is what stops the app, right after it came or the next time.
    @Test func whatStopsTheAppWhileItIsReadGoes() throws {
        var store = open().store
        try store.keep(named("One"), number: 1)
        store.takeNew()
        let place = folder.appending(path: "Own/list")
        _ = open().notes.begin(.readOwn, [.file(.list, place)])
        store = open().store
        #expect(try store.held().list.isEmpty)
        // Another one takes its place all the same.
        try store.keep(named("Two"), number: 2)
        store.takeNew()
        #expect(try names(store) == ["Two"])
        // The one that was left aside must not become the one before.
        _ = open().notes.begin(.readOwn, [.file(.list, place)])
        #expect(try open().store.held().list.isEmpty)
    }
}
