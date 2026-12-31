import CryptoKit
import Foundation
import Synchronization
import Testing

@testable import TrailKit

/// An edition with a map of both regions for the watch, as a phone or a watch has it open.
private func onPhone(_ edition: MadeUpEdition) async throws -> Edition {
    try await Phone(edition).library().open(isHiking: false)
}

private func written(_ number: Int = 1, _ watch: [String: Int] = ["east": 1, "west": 1]) throws -> MadeUpEdition {
    try .make { ($0.number, $0.watch) = (number, watch) }
}

private func hash(_ data: Data) -> String { SHA256.hash(data: data).hex }

struct MapsInTheIndexTests {
    private func read(_ edition: MadeUpEdition) throws -> AppIndex {
        try AppIndex(signed: edition.index, keys: [MadeUpEdition.key])
    }

    @Test func aRegionCanHaveAMapForTheWatch() throws {
        let edition = try written(1, ["east": 1])
        let index = try read(edition)
        #expect(index.regions.map { $0.watch?.name } == [edition.name("watch-east"), nil])
        // Nobody gets it with the trails, and it is no part of the hiker's own map.
        #expect(!(index.stateFiles + index.trailFiles).contains { $0.name.hasPrefix("watch") })
        #expect(index.regions[0].mapBytes == index.regions[1].mapBytes)
        #expect(try read(.make()).regions.allSatisfy { $0.watch == nil })
    }

    /// Nothing about a map holds up newer trails and closures.
    @Test func whatIsWrongWithOneCostsNothingElse() async throws {
        let (name, hash) = ("watch-east-aaaaaaaaaaaaaaaa.pmtiles", String(repeating: "a", count: 64))
        let entries: [Any] = [
            NSNull(), "later", 7, [String](), [String: Any](),
            ["name": "../\(name)", "bytes": 5, "sha256": hash], ["name": name, "bytes": 0, "sha256": hash],
            ["name": name, "bytes": 1 << 40, "sha256": hash], ["name": name, "bytes": 5, "sha256": "../a"],
            ["name": name, "bytes": "5", "sha256": hash], ["name": name, "sha256": hash],
            // Any name but its own.
            ["name": "watch-east.pmtiles", "bytes": 5, "sha256": hash],
            ["name": "watch-aaaaaaaaaaaaaaaa.pmtiles", "bytes": 5, "sha256": hash],
            ["name": "watch-west-aaaaaaaaaaaaaaaa.pmtiles", "bytes": 5, "sha256": hash],
            ["name": "watch-east-bbbbbbbbbbbbbbbb.pmtiles", "bytes": 5, "sha256": hash],
            ["name": "watch-east-aaaaaaaaaaaaaaaa.json.gz", "bytes": 5, "sha256": hash],
        ]
        for entry in entries {
            let edition = try MadeUpEdition.make({ ($0.number, $0.watch) = (2, ["east": 1, "west": 1]) }) { payload in
                // The state's own map only matters when the app is built.
                payload["watch"] = entry
                var regions = payload["regions"] as! [[String: Any]]
                regions[0]["watch"] = entry
                payload["regions"] = regions
            }
            #expect(try read(edition).regions.map { $0.watch != nil } == [false, true], "\(entry)")
            let phone = try Phone(.make())
            phone.server.set { $0.edition = edition }
            let library = phone.library()
            _ = try await library.open(isHiking: false)
            guard case .new(let new) = try await library.update() else { return #expect(Bool(false), "\(entry)") }
            #expect(new.watchMaps.map(\.region) == ["west"])
        }
    }
}

struct MapShelfTests {
    private let folder: URL
    private let shelf: MapShelf

    init() throws {
        folder = try temporaryFolder().appending(path: "Maps")
        shelf = MapShelf(folder: folder)
    }

    private func sent(_ data: Data) throws -> URL {
        let file = try temporaryFolder().appending(path: "sent")
        try data.write(to: file)
        return file
    }

    private func names(_ path: String = "") -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.appending(path: path).path)) ?? []).sorted()
    }

    private func map(_ edition: MadeUpEdition, _ region: String) -> Data {
        edition.files[edition.name("watch-\(region)")]!
    }

    @Test func aMapThatTheIndexNamesIsTaken() async throws {
        let made = try written()
        let edition = try await onPhone(made)
        let (east, west) = (hash(map(made, "east")), hash(map(made, "west")))
        #expect(shelf.wordNow(for: edition, isOn: true) == MapWord(wants: [east, west]))
        #expect(shelf.files.isEmpty && !shelf.hasNew)
        try shelf.keep(sent(map(made, "east")), as: east)
        // Until somebody has looked at it, it is no map.
        #expect(shelf.files.isEmpty && shelf.hasNew)
        #expect(try await shelf.tidy(for: edition, isOn: true))
        #expect(shelf.files.map(\.lastPathComponent) == ["east.\(east).pmtiles"] && !shelf.hasNew)
        #expect(try Data(contentsOf: shelf.files[0]) == map(made, "east"))
        #expect(shelf.wordNow(for: edition, isOn: true) == MapWord(has: ["east": east], wants: [west]))
        // The same once more changes nothing.
        try shelf.keep(sent(map(made, "east")), as: east)
        #expect(try await !shelf.tidy(for: edition, isOn: true))
        #expect(names() == ["east.\(east).pmtiles", "new"] && names("new").isEmpty)
        // It is out of the backups, as it can come again.
        #expect(try folder.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
    }

    @Test func theWordGoesOverAndComesBack() throws {
        let word = MapWord(has: ["east": "a"], wants: ["b", "c"], room: -20, app: "1.0-7")
        #expect(MapWord(message: word.message) == word)
        // Of an older app, or of a later one that says it in another way.
        #expect(MapWord(message: nil) == nil && MapWord(message: ["has": ["a"], "wants": ["b"], "room": 1]) == nil)
        #expect(PropertyListSerialization.propertyList(word.message, isValidFor: .binary))
    }

    /// Whatever the phone says about it.
    @Test func whatNoIndexNamesIsNoMap() async throws {
        let made = try written()
        let edition = try await onPhone(made)
        let good = map(made, "east")
        var other = good
        other[3] ^= 1
        for data in [other, good.dropLast(4), good + good, Data(), Data("from elsewhere".utf8)] {
            for name in [hash(good), hash(data), "../../x", nil] {
                try shelf.keep(sent(data), as: name)
                #expect(names("new").count == 1)
                #expect(try await !shelf.tidy(for: edition, isOn: true))
                #expect(shelf.files.isEmpty && names("new").isEmpty)
            }
        }
        // Neither is what somebody has put there by hand.
        try good.write(to: folder.appending(path: "watch-east.pmtiles"))
        try other.dropLast().write(to: folder.appending(path: "east.\(hash(good)).pmtiles"))
        try good.write(to: folder.appending(path: "north.\(hash(good)).pmtiles"))
        _ = try await shelf.tidy(for: edition, isOn: true)
        #expect(names() == ["new"])
    }

    /// The hiker always has one of the two, and a map that is open is still read from the file it began with.
    @Test func aNewerMapTakesThePlaceOfTheOlder() async throws {
        let id = try #require(MapTileID(zoom: 11, x: 500, y: 700))
        func region(_ name: String) throws -> Data {
            try MadeUpMap.file([
                (id, MadeUpMap.layer("places", [.init(kind: "town", name: name, shape: 1, parts: [[(1, 1)]])]))
            ])
        }
        func name(_ files: MapFiles) -> String? {
            files.forget()
            return files.tile(for: id)?.tile.names.first
        }
        let first = try MadeUpEdition.make { ($0.watch, $0.watchFiles) = (["east": 1], ["east": try! region("Old")]) }
        let next = try MadeUpEdition.make {
            ($0.number, $0.watch, $0.watchFiles) = (2, ["east": 2], ["east": try! region("New")])
        }
        try shelf.keep(sent(map(first, "east")), as: nil)
        _ = try await shelf.tidy(for: onPhone(first), isOn: true)
        let open = MapFiles(shelf.files)
        #expect(name(open) == "Old")
        // The trails that name the newer map are here, and it isn't yet.
        let edition = try await onPhone(next)
        #expect(try await !shelf.tidy(for: edition, isOn: true))
        let word = shelf.wordNow(for: edition, isOn: true)
        #expect(word.has == ["east": hash(map(first, "east"))] && word.wants == [hash(map(next, "east"))])
        #expect(name(open) == "Old")
        try shelf.keep(sent(map(next, "east")), as: nil)
        #expect(name(open) == "Old")
        #expect(try await shelf.tidy(for: edition, isOn: true))
        #expect(shelf.files.count == 1 && shelf.wordNow(for: edition, isOn: true).wants.isEmpty)
        #expect(name(open) == "Old" && name(MapFiles(shelf.files)) == "New")
    }

    @Test func mapsThatNoIndexNamesAnyMoreGo() async throws {
        let first = try written()
        for region in ["east", "west"] { try shelf.keep(sent(map(first, region)), as: nil) }
        _ = try await shelf.tidy(for: onPhone(first), isOn: true)
        #expect(shelf.files.count == 2)
        // When there is none at all, they could not be made this time. Nobody loses all of them for that.
        let without = try await onPhone(written(2, [:]))
        #expect(try await !shelf.tidy(for: without, isOn: true))
        #expect(shelf.files.count == 2 && shelf.wordNow(for: without, isOn: true).wants.isEmpty)
        #expect(try await shelf.tidy(for: onPhone(written(3, ["west": 1])), isOn: true))
        #expect(shelf.files.map(\.lastPathComponent).allSatisfy { $0.hasPrefix("west.") } && shelf.files.count == 1)
    }

    @Test func withoutTheHikersWishThereIsNone() async throws {
        let made = try written()
        let edition = try await onPhone(made)
        try shelf.keep(sent(map(made, "east")), as: nil)
        _ = try await shelf.tidy(for: edition, isOn: true)
        try shelf.keep(sent(map(made, "west")), as: nil)
        // It still says what it has.
        let word = shelf.wordNow(for: edition, isOn: false)
        #expect(word.has.count == 1 && word.wants.isEmpty)
        #expect(try await shelf.tidy(for: edition, isOn: false))
        #expect(shelf.files.isEmpty && !shelf.hasNew && shelf.wordNow(for: edition, isOn: false) == MapWord())
    }

    /// A hike has begun: the map waits as it came.
    @Test func whatIsStoppedGoesOnLater() async throws {
        let made = try written()
        let edition = try await onPhone(made)
        try shelf.keep(sent(map(made, "east")), as: nil)
        let task = Task {
            while !Task.isCancelled { await Task.yield() }
            return try await shelf.tidy(for: edition, isOn: true)
        }
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(shelf.files.isEmpty && shelf.hasNew)
        #expect(try await shelf.tidy(for: edition, isOn: true))
    }

    @Test func theWatchIsNeverFilled() async throws {
        let made = try written()
        let edition = try await onPhone(made)
        let free = Mutex(1_035_000_000)
        var shelf = shelf
        shelf.space = FreeSpace { _ in free.withLock { $0 } }
        #expect(shelf.wordNow(for: edition, isOn: true).room == 35)
        try shelf.keep(sent(map(made, "east")), as: nil)
        free.withLock { $0 = 999_999_999 }
        // It came while there was room, and by now there is none.
        #expect(try await !shelf.tidy(for: edition, isOn: true))
        #expect(!shelf.hasNew && shelf.wordNow(for: edition, isOn: true).room == -1)
        // Then not even that.
        #expect(throws: LibraryProblem.self) { try shelf.keep(sent(map(made, "east")), as: nil) }
        #expect(!shelf.hasNew)
        free.withLock { $0 = .max }
        #expect(shelf.wordNow(for: edition, isOn: true).room == MapWord.most)
        try shelf.keep(sent(map(made, "east")), as: nil)
        #expect(try await shelf.tidy(for: edition, isOn: true))
    }

    /// At every single change of the disk the power goes. What has the name of a map is a whole one, each time.
    @Test func noHalfMapIsEverUsed() async throws {
        let (first, next) = (try written(), try written(2, ["east": 2, "west": 1]))
        let (old, new) = (try await onPhone(first), try await onPhone(next))
        for changes in 0..<40 {
            let folder = try temporaryFolder().appending(path: "Maps")
            let shelf = MapShelf(folder: folder)
            try shelf.keep(sent(map(first, "east")), as: nil)
            _ = try await shelf.tidy(for: old, isOn: true)
            var cut = shelf
            cut.disk = Phone.fullDisk(after: changes)
            for region in ["east", "west"] { try? cut.keep(sent(map(next, region)), as: nil) }
            _ = try? await cut.tidy(for: new, isOn: true)
            for file in shelf.files {
                #expect(try hash(Data(contentsOf: file)) == file.lastPathComponent.split(separator: ".")[1])
            }
            // One of the east is there whenever it is.
            #expect(shelf.files.contains { $0.lastPathComponent.hasPrefix("east.") }, "\(changes)")
            for region in ["east", "west"] { try shelf.keep(sent(map(next, region)), as: nil) }
            _ = try await shelf.tidy(for: new, isOn: true)
            #expect(shelf.files.count == 2 && shelf.wordNow(for: new, isOn: true).wants.isEmpty)
            #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).count == 3)
        }
    }

    // MARK: Maps that stop the app

    private func appOpens(_ notes: URL, _ build: String = "1") -> MapShelf {
        MapShelf(folder: folder, notes: StepNotes(folder: notes, build: build))
    }

    /// While it is drawn, or while it is looked at. The app opens the next time without it, and the phone doesn't send it again.
    @Test(arguments: [StepNotes.Place.keepMap, .takeMap, .drawMap])
    func aMapThatStopsTheAppIsLeftAside(_ place: StepNotes.Place) async throws {
        let made = try written()
        let edition = try await onPhone(made)
        let east = hash(map(made, "east"))
        let notes = try temporaryFolder()
        var shelf = appOpens(notes)
        try shelf.keep(sent(map(made, "east")), as: east)
        _ = try await shelf.tidy(for: edition, isOn: true)
        #expect(shelf.files.count == 1)
        // Nothing ends this one.
        if place == .drawMap {
            _ = try #require(shelf.begin(drawing: shelf.files[0]))
        } else {
            _ = shelf.notes?.begin(place, [.init(.map, east)])
        }
        shelf = appOpens(notes)
        #expect(shelf.files.isEmpty && AsideWord(shelf.notes?.aside ?? []).maps == [east])
        let word = shelf.wordNow(for: edition, isOn: true)
        #expect(word.has.isEmpty && word.wants == [hash(map(made, "west"))])
        #expect(throws: LibraryProblem.self) { try shelf.keep(sent(map(made, "east")), as: east) }
        // Also when the phone doesn't say what it is.
        try shelf.keep(sent(map(made, "east")), as: nil)
        _ = try await shelf.tidy(for: edition, isOn: true)
        #expect(shelf.files.isEmpty && names() == ["new"])
        // Another app tries it again.
        #expect(appOpens(notes, "2").wordNow(for: edition, isOn: true).wants.count == 2)
        // And a newer map is another one.
        shelf = appOpens(notes)
        _ = try await shelf.tidy(for: onPhone(written(2, ["east": 2, "west": 1])), isOn: true)
        #expect(shelf.notes?.aside.isEmpty == true)
    }

    @Test func theMapInTheAppHasNoNote() throws {
        let shelf = appOpens(try temporaryFolder())
        #expect(shelf.begin(drawing: URL(filePath: "/app/Map/watch-michigan.pmtiles")) == nil)
    }

    @Test func thePhoneHearsWhichMapsAreAside() {
        let word = AsideWord([.init(.map, "a"), .init(.map, "b"), .edition(3)])
        #expect(
            AsideWord(message: word.message) == word && word.maps == ["a", "b"]
                && !AsideWord([.init(.map, "a")]).isEmpty)
        // An older watch app doesn't say it.
        #expect(AsideWord(message: ["editions": [3], "own": ["x"]]).maps.isEmpty)
    }
}
